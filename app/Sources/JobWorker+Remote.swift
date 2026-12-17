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

        // Count the bytes first, for the progress bar.
        var total: Int64 = 0
        for src in sources where !(kind == .move && sameServer(src, destination)) {
            total += src.isFileURL ? Self.size(of: src) : ((try? remoteSize(try client(src), src.path)) ?? 0)
        }
        publish { [total] in $0.totalBytes = total }
        startTime = Date()
        var errors: [String] = []

        for src in sources {
            if job.cancelRequested { return .cancelled }
            if !src.isFileURL, !RemoteName.isSafe(src.lastPathComponent) {
                errors.append(String(localized: "“\(src.lastPathComponent)”: not a name Bamboo will copy", comment: "%@ is a file name on a server"))
                continue
            }
            var target = destination.appendingPathComponent(src.lastPathComponent).normalized
            var replacing = false
            /// S3 and phones: a rename there is a copy, so the old item is removed, not set aside.
            var slowSwap = false
            if target == src.normalized || FileIdentity.same(target, src) {
                if kind == .move { continue }
                target = uniqueTarget(target, client: try? client(target))
            } else if !job.overwrite, exists(target) {
                switch resolveConflict(target, incoming: { side(src, deep: $0) }, existing: { side(target, deep: $0) }) {
                case .skip, .merge: continue
                case .cancel: return .cancelled
                case .keepBoth: target = uniqueTarget(target, client: try? client(target))
                case .replace:
                    // Removing a folder to put something from inside it in its place would remove
                    // the source with it. A server has no Trash to take it back from.
                    if holds(target, src) {
                        errors.append(String(localized: "“\(src.lastPathComponent)” cannot be replaced by an item it contains.", comment: "%@ is a file or folder name"))
                        continue
                    }
                    // The old item goes when the new one is complete (see `run`).
                    replacing = true
                    slowSwap = !(target.isFileURL || target.isSFTP || target.isFTP)
                }
            }
            publish { $0.currentName = src.lastPathComponent }
            let landing = replacing ? Self.temporaryName(beside: target) : target
            /// Takes away what a failed or cancelled replace wrote under the temporary name.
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
                    continue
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
                    return .cancelled
                }
                if replacing {
                    if target.isFileURL { try swapIn(landing, for: target) } else { try swapIn(landing.path, for: target.path, on: client(target), slow: slowSwap) }
                }
                if kind == .move {
                    if src.isFileURL { try fm.removeItem(at: src) } else { try client(src).removeRecursively(src.path) }
                }
            } catch {
                // A replace that already took the old item away keeps the new one: it is all that is left.
                if !(error is SafeReplace.Stranded) { discardLanding() }
                if job.cancelRequested { return .cancelled }
                errors.append("\(src.lastPathComponent): \(error.localizedDescription)")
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

    /// Folders nested deeper than this are a link pointing at its own parent, not real data.
    private static let maxDepth = 100

    private static func checkDepth(_ path: String) throws {
        if path.split(separator: "/").count > maxDepth {
            throw RemoteError.unexpected(String(localized: "folders nested more than \(maxDepth) deep (a link to itself?): \(path)", comment: "The number is a folder depth; %@ is a path"))
        }
    }

    private func remoteSize(_ client: RemoteClient, _ path: String) throws -> Int64 {
        try Self.checkDepth(path)
        let attrs = try client.stat(path)
        guard attrs.isDirectory else { return Int64(attrs.size ?? 0) }
        var total: Int64 = 0
        for entry in try client.list(path) {
            total += entry.attributes.isDirectory ? try remoteSize(client, path + "/" + entry.name) : Int64(entry.attributes.size ?? 0)
        }
        return total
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
        try Self.checkDepth(remote)
        let fm = FileManager.default
        let attrs = try client.stat(remote)
        if attrs.isDirectory {
            try fm.createDirectory(at: local, withIntermediateDirectories: true)
            for entry in try client.list(remote) {
                if job.cancelRequested { return }
                // The clients already drop unsafe names; checked again here, where it matters.
                guard RemoteName.isSafe(entry.name) else { continue }
                let child = local.appendingPathComponent(entry.name)
                guard child.isInside(local) else { continue }
                try download(client, remote + "/" + entry.name, child, counting: counting)
            }
        } else {
            try client.download(remote, to: local) { counting ? fileProgress($0) : !job.cancelRequested }
            if job.cancelRequested { return }
            if counting { fileDone(Int64(attrs.size ?? 0)) }
        }
        // Downloaded from a server: Gatekeeper asks before it runs, as for Safari's downloads.
        // Folders too, since an app is a folder. (Their contents were marked one by one above.)
        Quarantine.mark(local, recursive: false)
        // Keep the server's date and permissions on the copy, but never set-id bits or write
        // access for others: those are the server's to want, not ours to give.
        var keep: [FileAttributeKey: Any] = [:]
        if let date = attrs.modified { keep[.modificationDate] = date }
        if client.hasPermissions, let mode = attrs.permissions { keep[.posixPermissions] = NSNumber(value: mode & 0o0755) }
        try? fm.setAttributes(keep, ofItemAtPath: local.path)
    }
}
