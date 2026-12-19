import Foundation
import Darwin

/// One folder or file in the space map. Sizes are what the files take on disk.
struct DiskNode: Equatable, Sendable {
    var name: String
    var allocated: Int64
    var isDirectory: Bool
    /// A later name of a file already counted under another name (hard link): size 0. Merged into the
    /// aggregate of small items like any other small name.
    var isHardLink = false
    /// Stands for several items too small to draw (below 0.1 % of the whole); `items` says how many.
    var isSmallerItems = false
    var items = 1
    var children: [DiskNode] = []
}

extension DiskNode {
    /// Takes the item at a path of names out of the tree and returns it; every folder above gives
    /// up its size. Nil (and nothing changed) when the item is not there.
    mutating func remove(at path: [String]) -> DiskNode? {
        guard let name = path.first else { return nil }
        guard let index = children.firstIndex(where: { !$0.isSmallerItems && $0.name == name }) else { return nil }
        let removed: DiskNode?
        if path.count == 1 {
            removed = children.remove(at: index)
        } else {
            removed = children[index].remove(at: Array(path.dropFirst()))
        }
        if let removed { allocated -= removed.allocated }
        return removed
    }

    /// Puts an item back under the folder at `parent`; the folders above take its size again.
    /// False when that folder is not in the tree or already has an item of that name.
    mutating func insert(_ node: DiskNode, under parent: [String]) -> Bool {
        guard let name = parent.first else {
            guard isDirectory, !children.contains(where: { !$0.isSmallerItems && $0.name == node.name }) else { return false }
            children.append(node)
            // Largest first, the "smaller items" tile stays last.
            children.sort { a, b in
                if a.isSmallerItems != b.isSmallerItems { return b.isSmallerItems }
                return a.allocated > b.allocated
            }
            allocated += node.allocated
            return true
        }
        guard let index = children.firstIndex(where: { !$0.isSmallerItems && $0.name == name }) else { return false }
        guard children[index].insert(node, under: Array(parent.dropFirst())) else { return false }
        allocated += node.allocated
        return true
    }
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

    /// Walks the folder off the main thread and reports with a pruned
    /// copy of the tree (every 0.2 s at first, less often as the kept tree grows), then once more
    /// with `done` set. Ending the stream (the caller's task is cancelled) stops the walk. Walking rules come from `FolderWalk`: symbolic links are not
    /// followed, other volumes are left out. A file with several names is counted once.
    static func scan(_ root: URL, reportInterval: TimeInterval = 0.2) -> AsyncStream<DiskTree> {
        AsyncStream { continuation in
            let task = Task.detached(priority: .utility) {
                let scanner = Scanner()
                let top = Build(name: root.lastPathComponent.isEmpty ? root.path : root.lastPathComponent, isDirectory: true)
                var lastReport = Date()
                var interval = reportInterval
                scanner.onTick = {
                    if Date().timeIntervalSince(lastReport) > interval {
                        let started = Date()
                        continuation.yield(scanner.snapshot(top, done: false))
                        // A snapshot copies and sorts the whole kept tree: the bigger it gets, the
                        // less often, so reporting never takes more than about a tenth of the walk.
                        interval = max(reportInterval, Date().timeIntervalSince(started) * 10)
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
        /// Children added since the last time this folder was collapsed.
        var added = 0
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
        /// How many new children a folder gets before the small ones are merged.
        static let collapseEvery = 2000

        func walk(_ dir: URL, into parent: Build) {
            // The folder's own entries are read and closed first, then its subfolders are walked:
            // a deep tree must not keep one open enumerator (a file descriptor) per level.
            let subfolders = read(dir, into: parent)
            for url in subfolders {
                if Task.isCancelled { return }
                autoreleasepool {
                    if parent.added >= Scanner.collapseEvery { collapse(parent) }
                    let child = Build(name: url.lastPathComponent, isDirectory: true)
                    parent.children.append(child)
                    parent.added += 1
                    walk(url, into: child)
                    parent.allocated += child.allocated
                    collapse(child)
                    onTick()
                }
            }
        }

        /// Counts the files of a folder into `parent` and returns its subfolders, still to be walked.
        func read(_ dir: URL, into parent: Build) -> [URL] {
            if Task.isCancelled { return [] }
            var subfolders: [URL] = []
            // The enumerator reads a folder in batches, so a folder with a million names is never in
            // memory as a million URLs.
            guard let entries = FileManager.default.enumerator(
                at: dir, includingPropertiesForKeys: FolderWalk.keys, options: [.skipsSubdirectoryDescendants],
                errorHandler: { [self] failed, error in
                    let ns = error as NSError
                    let vanished = ns.domain == NSCocoaErrorDomain && (ns.code == NSFileReadNoSuchFileError || ns.code == NSFileNoSuchFileError)
                    if !vanished { unreadable.append(failed) }
                    return true
                }) else {
                unreadable.append(dir)
                return []
            }
            while let url = entries.nextObject() as? URL {
                if Task.isCancelled { return [] }
                // Foundation objects of one entry are released at once, not when the whole walk ends.
                autoreleasepool {
                    // A folder with a million names must not keep a million nodes until it ends.
                    if parent.added >= Scanner.collapseEvery { collapse(parent) }
                    switch FolderWalk.kind(of: url) {
                    case .volume, .other:
                        break
                    case .directory:
                        folders += 1
                        subfolders.append(url)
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
                        parent.added += 1
                    }
                    onTick()
                }
            }
            return subfolders
        }

        func linkID(_ url: URL) -> LinkID? {
            var st = stat()
            guard lstat(url.path, &st) == 0 else { return nil }
            return LinkID(dev: UInt64(UInt32(bitPattern: st.st_dev)), ino: UInt64(st.st_ino))
        }

        /// A folder drops the children already below the share of what is known so far, every few
        /// thousand entries while it is walked and once when it ends, so a disk (or one flat folder)
        /// with millions of files does not keep millions of nodes. The total only grows, so
        /// what a later, stricter cut keeps was never dropped here.
        func collapse(_ dir: Build) {
            let limit = Int64(Double(total) * DiskTree.smallShare)
            dir.added = 0
            // Only called between two entries of this folder, so no child is half walked.
            dir.children = dir.children.filter { c in
                guard c.allocated < limit else { return true }
                dir.smallBytes += c.allocated
                dir.smallItems += 1
                return false
            }
        }

        func snapshot(_ top: Build, done: Bool) -> DiskTree {
            let limit = Int64(Double(total) * DiskTree.smallShare)
            // A folder still being walked has not added its subfolders to its own size yet, so sizes
            // are summed here from the items: every snapshot adds up on each level, also after Stop.
            var sizes: [ObjectIdentifier: Int64] = [:]
            return DiskTree(root: copy(top, limit: limit, sizes: &sizes), files: files, folders: folders, unreadable: unreadable, done: done)
        }

        /// What a folder holds now: its merged small items and everything below it so far.
        func size(_ b: Build, _ sizes: inout [ObjectIdentifier: Int64]) -> Int64 {
            guard b.isDirectory else { return b.allocated }
            if let known = sizes[ObjectIdentifier(b)] { return known }
            var sum = b.smallBytes
            for c in b.children { sum += size(c, &sizes) }
            sizes[ObjectIdentifier(b)] = sum
            return sum
        }

        func copy(_ b: Build, limit: Int64, sizes: inout [ObjectIdentifier: Int64]) -> DiskNode {
            var node = DiskNode(name: b.name, allocated: size(b, &sizes), isDirectory: b.isDirectory, isHardLink: b.isHardLink)
            var bytes = b.smallBytes
            var items = b.smallItems
            for c in b.children {
                let childSize = size(c, &sizes)
                if childSize < limit {
                    bytes += childSize
                    items += 1
                } else {
                    node.children.append(copy(c, limit: limit, sizes: &sizes))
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
