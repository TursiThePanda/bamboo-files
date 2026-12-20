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
    /// What the scan counted for the item and everything below it, also what was merged away:
    /// a file is one file (a second name of a hard link too), a folder is itself and all it holds,
    /// a "smaller items" stand-in is the sum of the items it stands for.
    var files = 0
    var folders = 0
    var children: [DiskNode] = []
}

extension DiskNode {
    /// True when the disk no longer matches what the map shows at `path`, so that deleting it
    /// would take something else: a folder above has become a link (the path now leads somewhere
    /// else), or the item is a folder where the map has a file, or a link where it has a folder.
    /// An item that is gone is not a mismatch: the Trash says so itself.
    static func differsOnDisk(root: URL, path: [String], isDirectory: Bool) -> Bool {
        func kind(_ url: URL) -> mode_t? {
            var st = stat()
            return lstat(url.path, &st) == 0 ? st.st_mode & S_IFMT : nil
        }
        var url = root
        // The top of the scan itself may be a link the user chose; what is below it may not be.
        for (i, name) in path.enumerated() {
            url.appendPathComponent(name)
            guard let k = kind(url) else { return false }
            if i < path.count - 1 { if k != S_IFDIR { return true } } else {
                return isDirectory ? k != S_IFDIR : k == S_IFDIR
            }
        }
        return false
    }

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
        if let removed {
            allocated -= removed.allocated
            files -= removed.files
            folders -= removed.folders
        }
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
            files += node.files
            folders += node.folders
            return true
        }
        guard let index = children.firstIndex(where: { !$0.isSmallerItems && $0.name == name }) else { return false }
        guard children[index].insert(node, under: Array(parent.dropFirst())) else { return false }
        allocated += node.allocated
        files += node.files
        folders += node.folders
        return true
    }
}

extension DiskNode {
    /// What the item adds to the scan's counts (see `files`).
    var counts: (files: Int, folders: Int) { (files, folders) }
}

/// What a space-map scan found so far.
struct DiskTree: Equatable, Sendable {
    var root: DiskNode
    var files = 0
    var folders = 0

    /// Takes the item out (see `DiskNode.remove`) and its counts with it.
    mutating func remove(at path: [String]) -> DiskNode? {
        guard let node = root.remove(at: path) else { return nil }
        let c = node.counts
        files -= c.files
        folders -= c.folders
        return node
    }

    /// Puts the item back (see `DiskNode.insert`) and adds its counts again.
    mutating func insert(_ node: DiskNode, under parent: [String]) -> Bool {
        guard root.insert(node, under: parent) else { return false }
        let c = node.counts
        files += c.files
        folders += c.folders
        return true
    }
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
        var smallFiles = 0
        var smallFolders = 0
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

        /// One folder being walked: its subfolders and how many of them are already started.
        private struct Level {
            let build: Build
            let subfolders: [URL]
            var next = 0
        }

        /// The levels are kept in an array, not in recursion: how deep the folders go must not depend
        /// on the stack of the thread (a task thread has about half a megabyte).
        func walk(_ dir: URL, into top: Build) {
            // The folder's own entries are read and closed first, then its subfolders are walked:
            // a deep tree must not keep one open enumerator (a file descriptor) per level.
            var levels = [Level(build: top, subfolders: read(dir, into: top))]
            while let last = levels.indices.last {
                if Task.isCancelled { return }
                if levels[last].next < levels[last].subfolders.count {
                    let url = levels[last].subfolders[levels[last].next]
                    levels[last].next += 1
                    let parent = levels[last].build
                    autoreleasepool {
                        if parent.added >= Scanner.collapseEvery { collapse(parent) }
                        let child = Build(name: url.lastPathComponent, isDirectory: true)
                        parent.children.append(child)
                        parent.added += 1
                        levels.append(Level(build: child, subfolders: read(url, into: child)))
                    }
                } else {
                    let finished = levels.removeLast().build
                    guard let parent = levels.last?.build else { return }
                    autoreleasepool {
                        parent.allocated += finished.allocated
                        collapse(finished)
                        onTick()
                    }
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
                var memo: [ObjectIdentifier: (files: Int, folders: Int)] = [:]
                let n = counts(c, &memo)
                dir.smallFiles += n.files
                dir.smallFolders += n.folders
                return false
            }
        }

        func snapshot(_ top: Build, done: Bool) -> DiskTree {
            let limit = Int64(Double(total) * DiskTree.smallShare)
            // A folder still being walked has not added its subfolders to its own size yet, so sizes
            // are summed here from the items: every snapshot adds up on each level, also after Stop.
            var sizes: [ObjectIdentifier: Int64] = [:]
            var memo: [ObjectIdentifier: (files: Int, folders: Int)] = [:]
            return DiskTree(root: copy(top, limit: limit, sizes: &sizes, memo: &memo), files: files, folders: folders, unreadable: unreadable, done: done)
        }

        /// Files and folders of an item and everything below it, merged items included (a folder
        /// counts itself). Every folder under `b` is left in `memo`. Walks with its own stack.
        func counts(_ b: Build, _ memo: inout [ObjectIdentifier: (files: Int, folders: Int)]) -> (files: Int, folders: Int) {
            guard b.isDirectory else { return (1, 0) }
            if let known = memo[ObjectIdentifier(b)] { return known }
            var stack: [(build: Build, next: Int, sum: (files: Int, folders: Int))] = [(b, 0, (b.smallFiles, 1 + b.smallFolders))]
            var result = (files: 0, folders: 0)
            while let last = stack.indices.last {
                let build = stack[last].build
                if stack[last].next < build.children.count {
                    let c = build.children[stack[last].next]
                    stack[last].next += 1
                    if !c.isDirectory {
                        stack[last].sum.files += 1
                    } else if let known = memo[ObjectIdentifier(c)] {
                        stack[last].sum.files += known.files
                        stack[last].sum.folders += known.folders
                    } else {
                        stack.append((c, 0, (c.smallFiles, 1 + c.smallFolders)))
                    }
                } else {
                    let sum = stack.removeLast().sum
                    memo[ObjectIdentifier(build)] = sum
                    if let up = stack.indices.last {
                        stack[up].sum.files += sum.files
                        stack[up].sum.folders += sum.folders
                    } else { result = sum }
                }
            }
            return result
        }

        /// What a folder holds now: its merged small items and everything below it so far. Every
        /// folder under `b` is left in `sizes`. Walks with its own stack, like `walk`.
        func size(_ b: Build, _ sizes: inout [ObjectIdentifier: Int64]) -> Int64 {
            guard b.isDirectory else { return b.allocated }
            if let known = sizes[ObjectIdentifier(b)] { return known }
            var stack: [(build: Build, next: Int, sum: Int64)] = [(b, 0, b.smallBytes)]
            var result: Int64 = 0
            while let last = stack.indices.last {
                let build = stack[last].build
                if stack[last].next < build.children.count {
                    let c = build.children[stack[last].next]
                    stack[last].next += 1
                    if !c.isDirectory {
                        stack[last].sum += c.allocated
                    } else if let known = sizes[ObjectIdentifier(c)] {
                        stack[last].sum += known
                    } else {
                        stack.append((c, 0, c.smallBytes))
                    }
                } else {
                    let sum = stack.removeLast().sum
                    sizes[ObjectIdentifier(build)] = sum
                    if let up = stack.indices.last { stack[up].sum += sum } else { result = sum }
                }
            }
            return result
        }

        func copy(_ b: Build, limit: Int64, sizes: inout [ObjectIdentifier: Int64], memo: inout [ObjectIdentifier: (files: Int, folders: Int)]) -> DiskNode {
            struct Level {
                let build: Build
                var node: DiskNode
                var bytes: Int64
                var items: Int
                var smallFiles: Int
                var smallFolders: Int
                var next = 0
            }
            func level(_ c: Build, _ size: Int64) -> Level {
                let n = counts(c, &memo)
                return Level(build: c, node: DiskNode(name: c.name, allocated: size, isDirectory: c.isDirectory, isHardLink: c.isHardLink,
                                                      files: n.files, folders: n.folders),
                             bytes: c.smallBytes, items: c.smallItems, smallFiles: c.smallFiles, smallFolders: c.smallFolders)
            }
            var stack = [level(b, size(b, &sizes))]
            while true {
                let last = stack.count - 1
                if stack[last].next < stack[last].build.children.count {
                    let c = stack[last].build.children[stack[last].next]
                    stack[last].next += 1
                    let childSize = size(c, &sizes)
                    if childSize < limit {
                        stack[last].bytes += childSize
                        stack[last].items += 1
                        let n = counts(c, &memo)
                        stack[last].smallFiles += n.files
                        stack[last].smallFolders += n.folders
                    } else {
                        stack.append(level(c, childSize))
                    }
                } else {
                    var done = stack.removeLast()
                    done.node.children.sort { $0.allocated > $1.allocated }
                    if done.items > 0 {
                        done.node.children.append(DiskNode(name: "", allocated: done.bytes, isDirectory: false, isSmallerItems: true, items: done.items,
                                                          files: done.smallFiles, folders: done.smallFolders))
                    }
                    guard let up = stack.indices.last else { return done.node }
                    stack[up].node.children.append(done.node)
                }
            }
        }
    }
}
