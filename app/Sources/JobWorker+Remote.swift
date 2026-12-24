import AppKit
import Combine
import os

extension JobWorker {
    /// Upload, download, or server to server (a rename on the same server, else through a
    /// temporary local copy). Same conflict dialog, progress, pause and cancel as local copies.
    func runRemote() -> Result {
        let fm = FileManager.default
        /// Asked for each time: a server closes a connection that waits through a long transfer, and
        /// the pool then opens a new one (#63).
        func client(_ url: URL) throws -> RemoteClient {
            guard RemoteTarget(url) != nil else { throw RemoteError.connection(String(localized: "Not a server address")) }
            return try RemoteSessions.client(for: url)
        }
        /// Whether something has this name. Throws when that cannot be found out: it must never be
        /// taken for a free name, since the transfer would write over what is there.
        func present(_ url: URL) throws -> Bool {
            if url.isFileURL { return FolderMerge.localExists(url) }
            // Once more on a new connection: the first call may be the one that finds the old one dead.
            do { return try client(url).isPresent(url.path) } catch { return try client(url).isPresent(url.path) }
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
        let serverStore = ServerMergeStore({ try client($0) }, present: present)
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
        /// complete). Never takes the source away, except that a rename on one server moves it.
        /// Takes away what a failed or cancelled replace wrote under the temporary name; an item that
        /// was there before is never removed for a cancel or an error (#1, #2). Throws `Cancelled`
        /// when the job was cancelled.
        func put(_ src: URL, at wanted: URL, replacing: Bool) throws -> RemoteMerge.Sent {
            var target = wanted
            // An edited file goes back into its place: it keeps its permissions and its owner, and a
            // link to it stays a link.
            var edited: RemoteAttributes?
            var isLink = false
            if replacing, job.overwrite, !target.isFileURL {
                let server = try client(target)
                if try server.lstat(target.path).isSymlink {
                    let real = try server.realPath(target.path)
                    if real != target.path, let place = RemoteTarget(target) { target = place.url(path: real).normalized } else { isLink = true }
                }
                edited = try server.stat(target.path)
            }
            /// S3 and phones: a rename there is a copy, so the old item is removed, not set aside.
            let slowSwap = replacing && !(target.isFileURL || target.isSFTP || target.isFTP)
            /// S3 puts a new object in place of the old one only when all of it has arrived, so a file
            /// needs no temporary name there.
            var atomic = false
            if replacing, target.isS3, src.isFileURL {
                var isDir: ObjCBool = false
                atomic = try fm.fileExists(atPath: src.path, isDirectory: &isDir) && !isDir.boolValue && !client(target).stat(target.path).isDirectory
            }
            let landing = replacing && !atomic ? Self.temporaryName(beside: target) : target
            func removeLanding() {
                if atomic { return }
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
                    return .moved
                }
                var items = SourceItems()
                switch (src.isFileURL, landing.isFileURL) {
                case (true, false):
                    try upload(src, client(landing), landing.path, &items)
                case (false, true):
                    items = try download(client(src), src.path, landing)
                case (false, false):
                    // Server to server: through a temporary local copy.
                    let tmp = fm.temporaryDirectory.appendingPathComponent("bamboo-\(UUID().uuidString)")
                    try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
                    defer { try? fm.removeItem(at: tmp) }
                    let local = tmp.appendingPathComponent(src.lastPathComponent)
                    items = try download(client(src), src.path, local, counting: false)
                    if !job.cancelRequested {
                        var second = SourceItems()
                        try upload(local, client(landing), landing.path, &second)
                        // Nothing may be missing between the two halves.
                        for path in second.left + second.links { items.leave(path) }
                    }
                default:
                    try copy(src, to: landing)
                    items.arrived(file: src.path)
                }
                if job.cancelRequested { throw Cancelled() }
                if replacing && !atomic {
                    if target.isFileURL {
                        try swapIn(landing, for: target)
                    } else if let edited, try mustStay(edited, landing.path, on: client(landing)) || isLink {
                        // Not stopped by Cancel: half of the new content in the file is what must not happen.
                        let server = try client(target)
                        try SafeReplace.writeInto(using: landing.path, on: server) {
                            try server.upload(src, to: target.path, mode: (edited.permissions ?? 0) & 0o7777) { _ in true }
                        }
                    } else {
                        try swapIn(landing.path, for: target.path, on: client(target), slow: slowSwap)
                    }
                }
                if kind == .copy, !items.left.isEmpty {
                    errors.append("\(src.lastPathComponent): " + String(localized: "Some items could not be copied: \(SourceItems.names(items.left))", comment: "%@ is a list of file names"))
                }
                return .copied { [items] in
                    try items.takeAway(from: src.isFileURL ? LocalSource() : ServerSource(client: try client(src)))
                }
            } catch {
                // A cancelled copy leaves nothing behind. One that failed under its final name is
                // reported as incomplete by the caller. A replace that already took the old item away,
                // or was writing into it, keeps the new one: it is the only whole copy there.
                let cancelled = error is Cancelled || job.cancelRequested
                if error is SafeReplace.Stranded || error is SafeReplace.HalfWritten { throw error }
                if cancelled || replacing { removeLanding() }
                if cancelled { throw Cancelled() }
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
                unique: { [self] in try uniqueTarget($0, client: $0.isFileURL ? nil : client($0)) },
                left: leftBehind)
            let result = FolderMerge.merge(src, into: target, move: kind == .move, hooks: hooks)
            errors += result.errors
            return result.cancelled
        }

        /// Nothing was sent: it is not known whether the name is taken.
        func unchecked(_ src: URL, _ error: Error) {
            errors.append("\(src.lastPathComponent): " + String(localized: "Nothing was copied, because Bamboo could not check whether an item of this name is already there. \(error.localizedDescription)", comment: "%@ is the reason, a sentence of its own"))
            leftBehind(src)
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
            let taken: Bool
            do { taken = try present(target) } catch {
                unchecked(src, error)
                continue
            }
            if target == src.normalized || FileIdentity.same(target, src) {
                if kind == .move { continue }
                do { target = try uniqueTarget(target, client: target.isFileURL ? nil : client(target)) } catch {
                    unchecked(src, error)
                    continue
                }
            } else if taken, job.overwrite {
                replacing = true
            } else if taken {
                let mergeable = store(src).isMergeableFolder(src) && store(target).isMergeableFolder(target)
                let choice = resolveConflict(target, incoming: { side(src, deep: $0) }, existing: { side(target, deep: $0) }, merge: mergeable, noTrash: !target.isFileURL)
                switch choice {
                case .skip:
                    leftBehind(src)
                    continue
                case .cancel: return .cancelled
                case .keepBoth:
                    do { target = try uniqueTarget(target, client: target.isFileURL ? nil : client(target)) } catch {
                        unchecked(src, error)
                        continue
                    }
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
            var sent = false
            do {
                let how = try put(src, at: target, replacing: replacing)
                sent = true
                if kind == .move, case .copied(let takeAway) = how { try takeAway() }
            } catch is Cancelled {
                return .cancelled
            } catch {
                var text = "\(src.lastPathComponent): \(error.localizedDescription)"
                // A copy that stops halfway leaves what arrived under its final name (a replace takes it
                // away again): the message must say so, and where it lies.
                if !replacing, !sent, (try? present(target)) == true {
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
            // Neither has the name: both stay, and the message says where the new one is.
            do { try server.rename(aside, to: old) } catch { throw SafeReplace.Stranded(path: new, underlying: error) }
            throw error
        }
        try server.removeRecursively(aside)
    }

    /// Gives the new version of an edited file (complete under `path`) the owner and the permissions
    /// of the old one. True when the owner cannot be kept: the new content must then go into the old
    /// file, or a web server's own file would belong to someone else after an edit.
    private func mustStay(_ old: RemoteAttributes, _ path: String, on server: RemoteClient) throws -> Bool {
        guard server.hasPermissions else { return false }
        func sameOwner(_ new: RemoteAttributes) -> Bool { old.uid == nil || old.gid == nil || (new.uid == old.uid && new.gid == old.gid) }
        var same = sameOwner(try server.stat(path))
        if !same, let uid = old.uid, let gid = old.gid {
            try? server.setOwner(path, uid: uid, gid: gid)
            same = sameOwner(try server.stat(path))
        }
        // After the owner: a server takes the set-id bits off when that changes.
        if let mode = old.permissions { try? server.setPermissions(path, mode & 0o7777) }
        return !same
    }

    private func remoteSize(_ client: RemoteClient, _ path: String, isCancelled: () -> Bool) throws -> Int64 {
        try RemoteTree.size(client, path, isCancelled: isCancelled)
    }

    private func uniqueTarget(_ url: URL, client: RemoteClient?) throws -> URL {
        guard let client else { return FileQueue.uniqueURL(url) }
        let folder = url.deletingLastPathComponent().normalized
        let path = try RemoteFiles.uniquePath(client, folder.path, url.lastPathComponent)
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

    /// `items` gets what arrived and what was left out.
    private func upload(_ local: URL, _ client: RemoteClient, _ remote: String, inFolder: Bool = false, _ items: inout SourceItems) throws {
        let fm = FileManager.default
        let attrs = try? fm.attributesOfItem(atPath: local.path)
        let isLink = attrs?[.type] as? FileAttributeType == .typeSymbolicLink
        // Links inside a folder are skipped: following one would upload whatever it points at,
        // even ~/.ssh, from a folder that only looks harmless (one extracted from an archive, say).
        // A link picked on its own is meant, and uploads what it points to.
        if inFolder, isLink { items.skip(link: local.path); return }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: local.path, isDirectory: &isDir) else {
            // Gone since the folder was read, or a link that points nowhere.
            if inFolder { items.leave(local.path); return }
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: local.path])
        }
        let mode = (attrs?[.posixPermissions] as? NSNumber)?.uint32Value ?? (isDir.boolValue ? 0o755 : 0o644)
        if isDir.boolValue {
            if try !client.isPresent(remote) { try client.makeDirectory(remote) }
            if client.hasPermissions { try? client.setPermissions(remote, mode) }
            var inside = SourceItems()
            for child in try fm.contentsOfDirectory(at: local, includingPropertiesForKeys: nil) {
                if job.cancelRequested { return }
                try upload(child, client, remote + "/" + child.lastPathComponent, inFolder: true, &inside)
            }
            if isLink { items.add(inside, through: local.path) } else { items.arrived(folder: local.path); items.add(inside) }
        } else {
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            try client.upload(local, to: remote, mode: mode & 0o7777) { fileProgress($0) }
            if !job.cancelRequested {
                fileDone(size)
                items.arrived(file: local.path)
            }
        }
    }

    private func download(_ client: RemoteClient, _ remote: String, _ local: URL, counting: Bool = true) throws -> SourceItems {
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

/// A server, a bucket or a phone that a move takes items from.
struct ServerSource: SourceStore {
    let client: RemoteClient
    func removeItem(_ path: String) throws { try client.removeRecursively(path) }
    func removeEmptyDirectory(_ path: String) throws { try client.removeEmptyDirectory(path) }
}

/// A server, a bucket or a phone, for the folder merge.
final class ServerMergeStore: MergeStore {
    private let client: (URL) throws -> RemoteClient
    private let present: (URL) throws -> Bool

    init(_ client: @escaping (URL) throws -> RemoteClient, present: @escaping (URL) throws -> Bool) {
        self.client = client
        self.present = present
    }

    func names(_ folder: URL) throws -> [String] {
        // Names the clients would not hand over anyway are left out; they stay in the source.
        try client(folder).list(folder.path).map(\.name).filter { RemoteName.isSafe($0) }
    }

    func exists(_ url: URL) throws -> Bool { try present(url) }

    func isMergeableFolder(_ url: URL) -> Bool {
        guard !RemoteMerge.isPackageName(url.lastPathComponent), let attrs = try? client(url).lstat(url.path) else { return false }
        // lstat: a link to a folder (the parent, or another tree) is not a folder to merge into.
        return attrs.isRealFolder
    }

    func size(_ url: URL) -> Int64? {
        guard let attrs = try? client(url).stat(url.path), !attrs.isDirectory else { return nil }
        return attrs.size.map(Int64.init)
    }

    func removeIfEmpty(_ folder: URL) { try? client(folder).removeEmptyDirectory(folder.path) }
}
