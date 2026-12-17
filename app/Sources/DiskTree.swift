import Foundation
import Darwin

/// One folder or file in the space map. Sizes are what the files take on disk.
struct DiskNode: Equatable, Sendable {
    var name: String
    var allocated: Int64
    var isDirectory: Bool
    /// A later name of a file already counted under another name (hard link): size 0, always listed (never merged).
    var isHardLink = false
    /// Stands for several items too small to draw (below 0.1 % of the whole); `items` says how many.
    var isSmallerItems = false
    var items = 1
    var children: [DiskNode] = []
}

/// What a space-map scan found so far.
struct DiskTree: Equatable, Sendable {
    var root: DiskNode
    var files = 0
    var folders = 0
    /// Folders that could not be read (no permission): the window offers Full Disk Access for them.
    var unreadable: [URL] = []
    var done = false

    /// Items below this share of the whole are merged into "smaller items".
    static let smallShare = 0.001

    /// Walks the folder off the main thread and reports about five times a second with a pruned
    /// copy of the tree, then once more with `done` set. Ending the stream (the caller's task is
    /// cancelled) stops the walk. Walking rules come from `FolderWalk`: symbolic links are not
    /// followed, other volumes are left out. A file with several names is counted once.
    static func scan(_ root: URL) -> AsyncStream<DiskTree> {
        AsyncStream { continuation in
            let task = Task.detached(priority: .utility) {
                let scanner = Scanner()
                let top = Build(name: root.lastPathComponent.isEmpty ? root.path : root.lastPathComponent, isDirectory: true)
                var lastReport = Date()
                scanner.onTick = {
                    if Date().timeIntervalSince(lastReport) > 0.2 {
                        continuation.yield(scanner.snapshot(top, done: false))
                        lastReport = Date()
                    }
                }
                scanner.walk(root, into: top)
                if Task.isCancelled { continuation.finish(); return }
                continuation.yield(scanner.snapshot(top, done: true))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Mutable tree used during the walk; only the walking task touches it.
    private final class Build {
        let name: String
        let isDirectory: Bool
        var allocated: Int64 = 0
        var isHardLink = false
        /// Children already merged away while walking.
        var smallBytes: Int64 = 0
        var smallItems = 0
        var children: [Build] = []
        init(name: String, isDirectory: Bool) { self.name = name; self.isDirectory = isDirectory }
    }

    private final class Scanner: @unchecked Sendable {
        struct LinkID: Hashable { let dev: UInt64; let ino: UInt64 }

        var files = 0
        var folders = 0
        var total: Int64 = 0
        var unreadable: [URL] = []
        var seenLinks = Set<LinkID>()
        var onTick: () -> Void = {}

        func walk(_ dir: URL, into parent: Build) {
            if Task.isCancelled { return }
            let entries: [URL]
            do {
                entries = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: FolderWalk.keys)
            } catch {
                let ns = error as NSError
                let vanished = ns.domain == NSCocoaErrorDomain && (ns.code == NSFileReadNoSuchFileError || ns.code == NSFileNoSuchFileError)
                if !vanished { unreadable.append(dir) }
                return
            }
            for url in entries {
                if Task.isCancelled { return }
                switch FolderWalk.kind(of: url) {
                case .volume, .other:
                    break
                case .directory:
                    folders += 1
                    let child = Build(name: url.lastPathComponent, isDirectory: true)
                    parent.children.append(child)
                    walk(url, into: child)
                    parent.allocated += child.allocated
                    collapse(child)
                case .file(_, let allocated, let links):
                    files += 1
                    let child = Build(name: url.lastPathComponent, isDirectory: false)
                    if links > 1, let id = linkID(url), !seenLinks.insert(id).inserted {
                        child.isHardLink = true
                    } else {
                        child.allocated = allocated
                        parent.allocated += allocated
                        total += allocated
                    }
                    parent.children.append(child)
                }
                onTick()
            }
        }

        func linkID(_ url: URL) -> LinkID? {
            var st = stat()
            guard lstat(url.path, &st) == 0 else { return nil }
            return LinkID(dev: UInt64(UInt32(bitPattern: st.st_dev)), ino: UInt64(st.st_ino))
        }

        /// A finished folder drops the children already below the share of what is known so far, so
        /// a disk with millions of files does not keep millions of nodes. The total only grows, so
        /// what a later, stricter cut keeps was never dropped here.
        func collapse(_ dir: Build) {
            let limit = Int64(Double(total) * DiskTree.smallShare)
            dir.children = dir.children.filter { c in
                guard c.allocated < limit, !c.isHardLink else { return true }
                dir.smallBytes += c.allocated
                dir.smallItems += 1
                return false
            }
        }

        func snapshot(_ top: Build, done: Bool) -> DiskTree {
            let limit = Int64(Double(total) * DiskTree.smallShare)
            return DiskTree(root: copy(top, limit: limit), files: files, folders: folders, unreadable: unreadable, done: done)
        }

        func copy(_ b: Build, limit: Int64) -> DiskNode {
            var node = DiskNode(name: b.name, allocated: b.allocated, isDirectory: b.isDirectory, isHardLink: b.isHardLink)
            var bytes = b.smallBytes
            var items = b.smallItems
            for c in b.children {
                if c.allocated < limit, !c.isHardLink {
                    bytes += c.allocated
                    items += 1
                } else {
                    node.children.append(copy(c, limit: limit))
                }
            }
            node.children.sort { $0.allocated > $1.allocated }
            if items > 0 {
                node.children.append(DiskNode(name: "", allocated: bytes, isDirectory: false, isSmallerItems: true, items: items))
            }
            return node
        }
    }
}
