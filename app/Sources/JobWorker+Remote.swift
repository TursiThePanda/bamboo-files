import AppKit
import Combine
import os

extension JobWorker {
    /// Upload, download, or server to server (a rename on the same server, else through a
    /// temporary local copy). Same conflict dialog, progress, pause and cancel as local copies.
    func runRemote() -> Result {
        let fm = FileManager.default
        var clients: [String: RemoteClient] = [:]
        func client(_ url: URL) throws -> RemoteClient {
            guard let target = RemoteTarget(url) else { throw RemoteError.connection(String(localized: "Not a server address")) }
            if let c = clients[target.key] { return c }
            let c = try RemoteSessions.client(for: url)
            clients[target.key] = c
            return c
        }
        func exists(_ url: URL) -> Bool {
            url.isFileURL ? fm.fileExists(atPath: url.path) : ((try? client(url))?.exists(url.path) ?? false)
        }
        /// What the conflict dialog shows of an item: from the disk, or what the server says.
        func side(_ url: URL, deep: Bool = true) -> ConflictSide {
            if url.isFileURL { return .local(url, deep: deep, isCancelled: { [job] in job.cancelRequested }) }
            guard let attrs = try? client(url).stat(url.path) else { return ConflictSide(url: url) }
            return ConflictSide(url: url, isDirectory: attrs.isDirectory, size: attrs.isDirectory ? nil : attrs.size.map(Int64.init),
                                modified: attrs.modified)
        }
        func sameServer(_ a: URL, _ b: URL) -> Bool {
            !a.isFileURL && !b.isFileURL && RemoteTarget(a)?.key == RemoteTarget(b)?.key
        }

        /// Whether an item of the source is counted in the total (a rename on one server moves no bytes).
        func counted(_ src: URL) -> Bool { !(kind == .move && sameServer(src, destination)) }
        func sizeOf(_ url: URL, isCancelled: @escaping () -> Bool = { false }) -> Int64 {
            url.isFileURL ? Self.size(of: url, isCancelled: isCancelled) : ((try? remoteSize(try client(url), url.path, isCancelled: isCancelled)) ?? 0)
        }
        /// What stays behind (skipped, failed) will not be transferred: the bar must still reach its end.
        func leftBehind(_ src: URL) {
            guard counted(src) else { return }
            let size = sizeOf(src, isCancelled: { [job] in job.cancelRequested })
            publish { $0.totalBytes = max(0, $0.totalBytes - size) }
        }
        let localStore = LocalMergeStore()
        let serverStore = ServerMergeStore { try client($0) }
        func store(_ url: URL) -> MergeStore { url.isFileURL ? localStore : serverStore }

        // Count the bytes first, for the progress bar.
        // A folder on a server is looked through before anything is fetched: one that cannot be copied
        // (a link back into itself, no access) is left out with its reason, instead of being fetched
        // half. Nothing of it is counted.
        var total: Int64 = 0
        var refused: [String: String] = [:]
        for src in sources where counted(src) {
            if src.isFileURL { total += sizeOf(src); continue }
            do { total += try remoteSize(try client(src), src.path, isCancelled: { [job] in job.cancelRequested }) }
            catch is RemoteTree.Cancelled { return .cancelled }
            catch { refused[src.absoluteString] = error.localizedDescription }
        }
        publish { [total] in $0.totalBytes = total }
        startTime = Date()
        var errors: [String] = []

        struct Cancelled: Error {}

        /// Puts one item at `target` (the old item there, if `replacing`, goes when the new one is
        /// complete). Never takes the source away, except that a rename on one server moves it:
        /// returns true then. Takes away what a failed or cancelled replace wrote under the
        /// temporary name. Throws `Cancelled` when the job was cancelled.
        func put(_ src: URL, at target: URL, replacing: Bool) throws -> Bool {
            /// S3 and phones: a rename there is a copy, so the old item is removed, not set aside.
            let slowSwap = replacing && !(target.isFileURL || target.isSFTP || target.isFTP)
            let landing = replacing ? Self.temporaryName(beside: target) : target
            func discardLanding() {
                guard replacing else { return }
                if landing.isFileURL { try? fm.removeItem(at: landing) } else { try? client(landing).removeRecursively(landing.path) }
            }
            do {
                if kind == .move && sameServer(src, target) {
                    let server = try client(src)
                    try server.rename(src.path, to: landing.path)
                    if replacing {
                        do { try swapIn(landing.path, for: target.path, on: server, slow: slowSwap) } catch {
                            // The moved item sits under the temporary name: it goes back where it came from.
                            let back = (try? server.rename(landing.path, to: src.path)) != nil
                            if back, let stranded = error as? SafeReplace.Stranded { throw stranded.underlying }
                            throw error
                        }
                    }
                    return true
                }
                switch (src.isFileURL, landing.isFileURL) {
                case (true, false):
                    try upload(src, client(landing), landing.path)
                case (false, true):
                    try download(client(src), src.path, landing)
                case (false, false):
                    // Server to server: through a temporary local copy.
                    let tmp = fm.temporaryDirectory.appendingPathComponent("bamboo-\(UUID().uuidString)")
                    try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
                    defer { try? fm.removeItem(at: tmp) }
                    let local = tmp.appendingPathComponent(src.lastPathComponent)
                    try download(client(src), src.path, local, counting: false)
                    try upload(local, client(landing), landing.path)
                default:
                    try copy(src, to: landing)
                }
                if job.cancelRequested {
                    if landing.isFileURL { try? fm.removeItem(at: landing) } else { try? client(landing).removeRecursively(landing.path) }
                    throw Cancelled()
                }
                if replacing {
                    if target.isFileURL { try swapIn(landing, for: target) } else { try swapIn(landing.path, for: target.path, on: client(target), slow: slowSwap) }
                }
                return false
            } catch {
                if error is Cancelled { throw error }
                // A replace that already took the old item away keeps the new one: it is all that is left.
                if !(error is SafeReplace.Stranded) { discardLanding() }
                if job.cancelRequested { throw Cancelled() }
                throw error
            }
        }

        /// The folder merge: both folders are walked, only what is missing or chosen is transferred.
        /// Returns true when the job was cancelled.
        func mergeFolder(_ src: URL, into target: URL) -> Bool {
            let hooks = RemoteMerge.hooks(
                move: kind == .move,
                store: store,
                transfer: RemoteMerge.Move(
                    copy: { s, d in try put(s, at: d, replacing: false) },
                    replace: { [self] s, d in
                        // The item to be replaced must not hold the one that replaces it.
                        if holds(d, s) {
                            throw RemoteError.unexpected(String(localized: "“\(d.lastPathComponent)” cannot be replaced by an item it contains.", comment: "%@ is a file or folder name"))
                        }
                        return try put(s, at: d, replacing: true)
                    }),
                isCancelled: { [job] in job.cancelRequested },
                decide: { [self] s, d in
                    // Folder against file (either way) is asked like any conflict; Merge is not offered.
                    switch resolveConflict(d, incoming: { side(s, deep: $0) }, existing: { side(d, deep: $0) }, noTrash: !d.isFileURL) {
                    case .replace, .merge: return .replace
                    case .keepBoth: return .keepBoth
                    case .skip: return .skip
                    case .cancel: return .cancel
                    }
                },
                unique: { [self] in uniqueTarget($0, client: try? client($0)) },
                left: leftBehind)
            let result = FolderMerge.merge(src, into: target, move: kind == .move, hooks: hooks)
            errors += result.errors
            return result.cancelled
        }

        for src in sources {
            if job.cancelRequested { return .cancelled }
            if !src.isFileURL, !RemoteName.isSafe(src.lastPathComponent) {
                errors.append(String(localized: "“\(src.lastPathComponent)”: not a name Bamboo will copy", comment: "%@ is a file name on a server"))
                leftBehind(src)
                continue
            }
            if let reason = refused[src.absoluteString] {
                errors.append("\(src.lastPathComponent): \(reason)")
                continue
            }
            var target = destination.appendingPathComponent(src.lastPathComponent).normalized
            var replacing = false
            var merging = false
            if target == src.normalized || FileIdentity.same(target, src) {
                if kind == .move { continue }
                target = uniqueTarget(target, client: try? client(target))
            } else if !job.overwrite, exists(target) {
                let mergeable = store(src).isMergeableFolder(src) && store(target).isMergeableFolder(target)
                let choice = resolveConflict(target, incoming: { side(src, deep: $0) }, existing: { side(target, deep: $0) }, merge: mergeable, noTrash: !target.isFileURL)
                switch choice {
                case .skip:
                    leftBehind(src)
                    continue
                case .cancel: return .cancelled
                case .keepBoth: target = uniqueTarget(target, client: try? client(target))
                case .merge, .replace:
                    // Removing a folder to put something from inside it in its place would remove
                    // the source with it; merging a folder with one that holds it would never end.
                    if holds(target, src) || (choice == .merge && holds(src, target)) {
                        errors.append(choice == .merge
                            ? String(localized: "“\(src.lastPathComponent)” cannot be merged with a folder that contains it.", comment: "%@ is a folder name")
                            : String(localized: "“\(src.lastPathComponent)” cannot be replaced by an item it contains.", comment: "%@ is a file or folder name"))
                        leftBehind(src)
                        continue
                    }
                    // The old item goes when the new one is complete (see `put`).
                    if choice == .merge { merging = true } else { replacing = true }
                }
            }
            publish { $0.currentName = src.lastPathComponent }
            if merging {
                if mergeFolder(src, into: target) { return .cancelled }
                continue
            }
            let existedBefore = exists(target)
            do {
                let moved = try put(src, at: target, replacing: replacing)
                if kind == .move && !moved {
                    if src.isFileURL { try fm.removeItem(at: src) } else { try client(src).removeRecursively(src.path) }
                }
            } catch is Cancelled {
                return .cancelled
            } catch {
                var text = "\(src.lastPathComponent): \(error.localizedDescription)"
                // A copy that stops halfway leaves what arrived under its final name (a replace takes it
                // away again): the message must say so, and where it lies.
                if !replacing, !(error is SafeReplace.Stranded), !existedBefore, exists(target) {
                    let place = target.isFileURL ? target.path : target.absoluteString
                    text += "\n" + String(localized: "The copy is incomplete. What arrived is left in \(place)", comment: "%@ is the path of the unfinished copy")
                }
                errors.append(text)
            }
        }
        return errors.isEmpty ? .ok : .failed(errors.joined(separator: "\n"))
    }

    /// Whether `item` lies inside `folder`: by file identity on this Mac, by address on a server.
    private func holds(_ folder: URL, _ item: URL) -> Bool {
        if folder.isFileURL && item.isFileURL {
            guard let id = FileIdentity(folder) else { return false }
            return FileIdentity.chain(item.deletingLastPathComponent()).contains(id)
        }
        return item.normalized.absoluteString.hasPrefix(folder.normalized.absoluteString + "/")
    }

    /// Replace on a server, the last step: the old item steps aside, the new one (complete under
    /// its temporary name) takes its place, then the old one is removed. If the new one cannot
    /// take the name, the old one gets it back.
    private func swapIn(_ new: String, for old: String, on server: RemoteClient, slow: Bool) throws {
        if slow { return try SafeReplace.swapIn(new, for: old, on: server) }
        let aside = (old as NSString).deletingLastPathComponent + "/.bamboo-replaced-\(UUID().uuidString)"
        try server.rename(old, to: aside)
        do { try server.rename(new, to: old) } catch {
            try? server.rename(aside, to: old)
            throw error
        }
        try server.removeRecursively(aside)
    }

    private func remoteSize(_ client: RemoteClient, _ path: String, isCancelled: () -> Bool) throws -> Int64 {
        try RemoteTree.size(client, path, isCancelled: isCancelled)
    }

    private func uniqueTarget(_ url: URL, client: RemoteClient?) -> URL {
        if url.isFileURL { return FileQueue.uniqueURL(url) }
        guard let client else { return url }
        let folder = url.deletingLastPathComponent().normalized
        let path = RemoteFiles.uniquePath(client, folder.path, url.lastPathComponent)
        return folder.appendingPathComponent((path as NSString).lastPathComponent)
    }

    /// Progress inside one file; returns false when the job was cancelled.
    private func fileProgress(_ done: Int64) -> Bool {
        while job.pauseRequested && !job.cancelRequested { Thread.sleep(forTimeInterval: 0.2) }
        currentBytes = done
        report(force: false)
        return !job.cancelRequested
    }

    private func fileDone(_ size: Int64) {
        finishedBytes += size
        currentBytes = 0
        report(force: true)
    }

    private func upload(_ local: URL, _ client: RemoteClient, _ remote: String, inFolder: Bool = false) throws {
        let fm = FileManager.default
        let attrs = try? fm.attributesOfItem(atPath: local.path)
        // Links inside a folder are skipped: following one would upload whatever it points at,
        // even ~/.ssh, from a folder that only looks harmless (one extracted from an archive, say).
        // A link picked on its own is meant, and uploads what it points to.
        if inFolder, attrs?[.type] as? FileAttributeType == .typeSymbolicLink { return }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: local.path, isDirectory: &isDir) else { return }
        let mode = (attrs?[.posixPermissions] as? NSNumber)?.uint32Value ?? (isDir.boolValue ? 0o755 : 0o644)
        if isDir.boolValue {
            if !client.exists(remote) { try client.makeDirectory(remote) }
            if client.hasPermissions { try? client.setPermissions(remote, mode) }
            for child in try fm.contentsOfDirectory(at: local, includingPropertiesForKeys: nil) {
                if job.cancelRequested { return }
                try upload(child, client, remote + "/" + child.lastPathComponent, inFolder: true)
            }
        } else {
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            try client.upload(local, to: remote, mode: mode & 0o7777) { fileProgress($0) }
            if !job.cancelRequested { fileDone(size) }
        }
    }

    private func download(_ client: RemoteClient, _ remote: String, _ local: URL, counting: Bool = true) throws {
        try RemoteTree.download(client, remote, local, RemoteTree.DownloadHooks(
            isCancelled: { [job] in job.cancelRequested },
            progress: counting ? { [self] in fileProgress($0) } : nil,
            fileDone: counting ? { [self] in fileDone($0) } : nil,
            finish: { local, attrs in
                // Downloaded from a server: Gatekeeper asks before it runs, as for Safari's downloads.
                // Folders too, since an app is a folder. (Their contents were marked one by one above.)
                Quarantine.mark(local, recursive: false)
                // Keep the server's date and permissions on the copy, but never set-id bits or write
                // access for others: those are the server's to want, not ours to give.
                var keep: [FileAttributeKey: Any] = [:]
                if let date = attrs.modified { keep[.modificationDate] = date }
                if client.hasPermissions, let mode = attrs.permissions { keep[.posixPermissions] = NSNumber(value: mode & 0o0755) }
                try? FileManager.default.setAttributes(keep, ofItemAtPath: local.path)
            }))
    }
}

/// A server, a bucket or a phone, for the folder merge.
final class ServerMergeStore: MergeStore {
    private let client: (URL) throws -> RemoteClient

    init(_ client: @escaping (URL) throws -> RemoteClient) { self.client = client }

    func names(_ folder: URL) throws -> [String] {
        // Names the clients would not hand over anyway are left out; they stay in the source.
        try client(folder).list(folder.path).map(\.name).filter { RemoteName.isSafe($0) }
    }

    func exists(_ url: URL) -> Bool { (try? client(url))?.exists(url.path) ?? false }

    func isMergeableFolder(_ url: URL) -> Bool {
        guard !RemoteMerge.isPackageName(url.lastPathComponent), let attrs = try? client(url).lstat(url.path) else { return false }
        // lstat: a link to a folder (the parent, or another tree) is not a folder to merge into.
        return attrs.isRealFolder
    }

    func size(_ url: URL) -> Int64? {
        guard let attrs = try? client(url).stat(url.path), !attrs.isDirectory else { return nil }
        return attrs.size.map(Int64.init)
    }

    func remove(_ url: URL) throws { try client(url).removeRecursively(url.path) }
    func removeIfEmpty(_ folder: URL) { try? client(folder).removeEmptyDirectory(folder.path) }
}
