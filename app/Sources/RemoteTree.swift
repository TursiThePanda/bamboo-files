import Foundation

/// How a copy from a server walks a folder tree.
enum RemoteTree {
    /// Folders nested deeper than this are a link pointing at its own parent, not real data.
    static let maxDepth = 100

    static func checkDepth(_ path: String) throws {
        if path.split(separator: "/").count > maxDepth {
            throw RemoteError.unexpected(String(localized: "folders nested more than \(maxDepth) deep (a link to itself?): \(path)", comment: "The number is a folder depth; %@ is a path"))
        }
    }

    /// A folder that holds a link back into itself: a copy would never end.
    struct LinkLoop: LocalizedError {
        let link: String
        var errorDescription: String? {
            String(localized: "A link inside leads back into the folder itself, so it cannot be copied: \(link)", comment: "%@ is the path of the link on the server")
        }
    }

    /// The server answered that this one item cannot be had (a link that points nowhere, no right to
    /// read it). A broken connection, a full disk and anything unknown are not that: the walk ends.
    static func isOfOneItem(_ error: Error) -> Bool {
        switch error {
        case RemoteError.status(let code, _): return ![6, 7].contains(code)   // no connection, connection lost
        case FTPError.reply(let code, _): return (500...599).contains(code) && code != 530
        case S3Error.service(let status, let code, _):
            // A key or a clock that is wrong fails for every item alike.
            return (400...499).contains(status) && status != 401
                && !["ExpiredToken", "RequestTimeTooSkewed", "InvalidAccessKeyId", "SignatureDoesNotMatch"].contains(code)
        default: return false
        }
    }

    /// The walk was cancelled by the user: not an error of the item.
    struct Cancelled: Error {}

    /// A link whose real path cannot be found: the message names the link.
    private static func realPath(_ client: RemoteClient, _ link: String) throws -> String {
        do { return try client.realPath(link) } catch {
            throw RemoteError.unexpected(String(localized: "Cannot tell where the link leads: \(link) (\(error.localizedDescription))", comment: "%@ is the path of a link on the server, then the reason"))
        }
    }

    /// The bytes a copy of `path` will transfer. This is also the look before a copy starts: it lists
    /// every folder but fetches nothing, and it throws when a link leads to a folder the walk is
    /// already inside (a link to the parent, or two links to each other), or when folders nest too
    /// deep. A link to a sibling folder is not a loop and is counted like any folder.
    /// Throws `Cancelled` when `isCancelled` turns true.
    static func size(_ client: RemoteClient, _ path: String, isCancelled: () -> Bool = { false }) throws -> Int64 {
        try size(client, path, inside: [try realPath(client, path)], isCancelled: isCancelled)
    }

    /// `inside` holds the real paths of the folders the walk is in, the last one being `path`.
    private static func size(_ client: RemoteClient, _ path: String, inside: [String], isCancelled: () -> Bool) throws -> Int64 {
        if isCancelled() { throw Cancelled() }
        try checkDepth(path)
        let attrs = try client.stat(path)
        guard attrs.isDirectory else { return attrs.byteCount ?? 0 }
        var total: Int64 = 0
        for entry in try client.list(path) {
            let child = path + "/" + entry.name
            guard entry.attributes.isDirectory else { total = total.addingCapped(entry.attributes.byteCount ?? 0); continue }
            // A real folder lies where its parent does; only a link has to be asked where it leads.
            let real = entry.attributes.isSymlink ? try realPath(client, child) : ((inside.last ?? "") == "/" ? "" : (inside.last ?? "")) + "/" + entry.name
            if inside.contains(real) { throw LinkLoop(link: child) }
            do { total = total.addingCapped(try size(client, child, inside: inside + [real], isCancelled: isCancelled)) } catch {
                // A folder inside that cannot be read: the copy leaves it out and says so (#66).
                guard isOfOneItem(error) else { throw error }
            }
        }
        return total
    }

    /// What the walk of a download reports to its caller.
    struct DownloadHooks {
        var isCancelled: () -> Bool
        /// Bytes of the file being fetched; false stops it. Nil when the bytes are not counted.
        var progress: ((Int64) -> Bool)?
        /// A whole file is done.
        var fileDone: ((Int64) -> Void)?
        /// An item (file or folder) is complete: marks and dates are put on it.
        var finish: (URL, RemoteAttributes) -> Void
    }

    /// Copies `remote` (a file or a folder with everything in it) to `local`, and says what of it
    /// arrived. Not complete when the walk was cancelled.
    @discardableResult
    static func download(_ client: RemoteClient, _ remote: String, _ local: URL, _ hooks: DownloadHooks) throws -> SourceItems {
        var items = SourceItems()
        try download(client, remote, local, hooks, isLink: (try? client.lstat(remote))?.isSymlink ?? false, &items)
        return items
    }

    private static func download(_ client: RemoteClient, _ remote: String, _ local: URL, _ hooks: DownloadHooks,
                                 isLink: Bool, _ items: inout SourceItems) throws {
        try checkDepth(remote)
        let fm = FileManager.default
        let attrs = try client.stat(remote)
        if attrs.isDirectory {
            try fm.createDirectory(at: local, withIntermediateDirectories: true)
            var inside = SourceItems()
            for entry in try client.list(remote) {
                if hooks.isCancelled() { return }
                let path = remote + "/" + entry.name
                let child = local.appendingPathComponent(entry.name)
                // The clients already drop unsafe names; checked again here, where it matters.
                // The folder was made by this copy, so a name that is taken is Report.txt beside
                // report.txt: two files on the server, one on a Mac's disk. The first one stays (#62).
                guard RemoteName.isSafe(entry.name), child.isInside(local), !SourceItems.isThere(child) else {
                    inside.leave(path)
                    continue
                }
                do { try download(client, path, child, hooks, isLink: entry.attributes.isSymlink, &inside) } catch {
                    // One dangling link must not stop the rest of the folder (#66). It is reported at the
                    // end, and a move leaves it in the source with the folders it is in.
                    guard isOfOneItem(error) else { throw error }
                    if hooks.isCancelled() { return }
                    // Half of a file under its final name would look complete. (Of a folder only the empty one goes.)
                    if unlink(child.path) != 0 { rmdir(child.path) }
                    // A phone does not say that it was this Mac's disk that is full.
                    if let free = try? local.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity,
                       !entry.attributes.isDirectory, (entry.attributes.byteCount ?? 0) > Int64(free) {
                        throw CocoaError(.fileWriteOutOfSpace, userInfo: [NSFilePathErrorKey: child.path])
                    }
                    hooks.fileDone?(entry.attributes.isDirectory ? 0 : entry.attributes.byteCount ?? 0)
                    inside.leave(path, because: error.localizedDescription)
                }
            }
            if isLink { items.add(inside, through: remote) } else { items.arrived(folder: remote); items.add(inside) }
        } else {
            try client.download(remote, to: local) { hooks.progress?($0) ?? !hooks.isCancelled() }
            if hooks.isCancelled() { return }
            // Less than the server has: not arrived, so a move must not take the original (#128). More is
            // fine, the file may have grown since.
            if client.sizesAreExact, let size = attrs.byteCount, let here = byteCount(local), here < size {
                throw RemoteError.status(4, String(localized: "The file did not arrive whole.", comment: "After an upload or a download: the sizes differ"))
            }
            hooks.fileDone?(attrs.byteCount ?? 0)
            items.arrived(file: remote)
        }
        hooks.finish(local, attrs)
    }

    private static func byteCount(_ local: URL) -> Int64? {
        var info = stat()
        return stat(local.path, &info) == 0 ? Int64(info.st_size) : nil
    }
}
