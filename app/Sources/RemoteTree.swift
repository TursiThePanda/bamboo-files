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

    /// The bytes a copy of `path` will transfer.
    static func size(_ client: RemoteClient, _ path: String) throws -> Int64 {
        try checkDepth(path)
        let attrs = try client.stat(path)
        guard attrs.isDirectory else { return Int64(attrs.size ?? 0) }
        var total: Int64 = 0
        for entry in try client.list(path) {
            total += entry.attributes.isDirectory ? try size(client, path + "/" + entry.name) : Int64(entry.attributes.size ?? 0)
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

    /// Copies `remote` (a file or a folder with everything in it) to `local`.
    static func download(_ client: RemoteClient, _ remote: String, _ local: URL, _ hooks: DownloadHooks) throws {
        try checkDepth(remote)
        let fm = FileManager.default
        let attrs = try client.stat(remote)
        if attrs.isDirectory {
            try fm.createDirectory(at: local, withIntermediateDirectories: true)
            for entry in try client.list(remote) {
                if hooks.isCancelled() { return }
                // The clients already drop unsafe names; checked again here, where it matters.
                guard RemoteName.isSafe(entry.name) else { continue }
                let child = local.appendingPathComponent(entry.name)
                guard child.isInside(local) else { continue }
                try download(client, remote + "/" + entry.name, child, hooks)
            }
        } else {
            try client.download(remote, to: local) { hooks.progress?($0) ?? !hooks.isCancelled() }
            if hooks.isCancelled() { return }
            hooks.fileDone?(Int64(attrs.size ?? 0))
        }
        hooks.finish(local, attrs)
    }
}
