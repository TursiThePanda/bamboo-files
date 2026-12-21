import Foundation

// Run with scripts/test.sh. Compiled together with app/Sources/FolderWalk.swift, FolderSize.swift and DiskTree.swift.

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

nonisolated(unsafe) let fm = FileManager.default   // the tests run on one thread
let parent = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory())
let prefix = "bamboo-disktree-"

/// Removes a test folder whose deepest path is longer than one system call takes (PATH_MAX, 1024):
/// goes down the chain of "d" folders with chdir and removes them from the bottom up with short
/// relative paths. What is left is removed the plain way.
func removeDeep(_ root: URL) {
    let home = fm.currentDirectoryPath
    defer { _ = chdir(home) }
    if chdir(root.appendingPathComponent("deepest").path) == 0 {
        var depth = 0
        while chdir("d") == 0 { depth += 1 }
        for _ in 0..<depth { _ = chdir(".."); try? fm.removeItem(atPath: "d") }
    }
    _ = chdir(home)
    // The locked test folder has to be readable again before it can be removed.
    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appendingPathComponent("locked/secret").path)
    try? fm.removeItem(at: root)
}

// A run that crashed or was killed leaves its folder behind (nothing runs then): clear those first.
// Two minutes is long past any run of this test, so a run going on at the same time is left alone.
for url in (try? fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)) ?? [] where url.lastPathComponent.hasPrefix(prefix) {
    let when = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    if when.map({ Date().timeIntervalSince($0) > 120 }) ?? true { removeDeep(url) }
}

let base = parent.appendingPathComponent("\(prefix)\(UUID().uuidString)")
try fm.createDirectory(at: base, withIntermediateDirectories: true)
// atexit runs at the normal end and at every exit(), the failing one too; a defer runs only at the former.
atexit { removeDeep(base) }

func write(_ url: URL, _ size: Int) throws {
    try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(repeating: 0x41, count: size).write(to: url)
}

func scan(_ url: URL) async -> DiskTree? {
    var last: DiskTree?
    for await t in DiskTree.scan(url) { last = t }
    return last
}

func find(_ node: DiskNode, _ name: String) -> DiskNode? {
    if node.name == name { return node }
    for c in node.children { if let f = find(c, name) { return f } }
    return nil
}

func sizeOf(_ url: URL) async -> FolderSize {
    var last = FolderSize()
    for await s in FolderSize.measure([url]) { last = s }
    return last
}

// Plain tree: totals match FolderSize (same shared walk), children sorted by size.
let plain = base.appendingPathComponent("plain")
try write(plain.appendingPathComponent("big.bin"), 3_000_000)
try write(plain.appendingPathComponent("sub/mid.bin"), 1_000_000)
try write(plain.appendingPathComponent("sub/deep/x.bin"), 500_000)
try fm.createSymbolicLink(at: plain.appendingPathComponent("link"), withDestinationURL: plain.appendingPathComponent("sub"))
if let t = await scan(plain) {
    let fs = await sizeOf(plain)
    check(t.done, "final snapshot is marked done")
    check(t.root.allocated == fs.allocated, "total equals FolderSize allocated (\(t.root.allocated))")
    check(t.files == fs.files && t.folders == fs.folders, "file and folder counts equal FolderSize")
    check(t.files == 3 && t.folders == 2, "symlink is not followed or counted")
    check(t.root.children.map(\.name).first == "big.bin", "children sorted largest first")
    check(find(t.root, "sub")?.allocated == (find(t.root, "mid.bin")?.allocated ?? 0) + (find(t.root, "x.bin")?.allocated ?? 0), "folder size is the sum of its children")
    check(t.unreadable.isEmpty, "nothing unreadable")
} else { check(false, "plain scan produced a snapshot") }

// Hard links: counted once, the second name stays listed with size 0.
let one = base.appendingPathComponent("one")
let two = base.appendingPathComponent("two")
try write(one.appendingPathComponent("a.bin"), 200_000)
try write(two.appendingPathComponent("a.bin"), 200_000)
try fm.linkItem(at: two.appendingPathComponent("a.bin"), to: two.appendingPathComponent("b.bin"))
if let t1 = await scan(one), let t2 = await scan(two) {
    check(t2.root.allocated == t1.root.allocated, "hard link adds no space (\(t2.root.allocated))")
    let a = find(t2.root, "a.bin"), b = find(t2.root, "b.bin")
    check((a == nil) != (b == nil), "one name is listed, the other is merged away")
    let agg = t2.root.children.first { $0.isSmallerItems }
    check(agg?.items == 1 && agg?.allocated == 0, "the duplicate name is a 0-byte item in the aggregate")
    check(t2.files == 2, "both names count as files")
} else { check(false, "hard link scans produced snapshots") }

// Small items are merged into one aggregate whose sum is kept.
let many = base.appendingPathComponent("many")
try write(many.appendingPathComponent("huge.bin"), 20_000_000)
for i in 0..<30 { try write(many.appendingPathComponent("tiny\(i).txt"), 10) }
if let t = await scan(many) {
    let agg = t.root.children.first { $0.isSmallerItems }
    check(agg != nil && agg?.items == 30, "30 tiny files merged into one aggregate (\(agg?.items ?? -1))")
    check(t.root.children.count == 2, "root shows the big file and the aggregate")
    check(t.root.allocated == t.root.children.reduce(0) { $0 + $1.allocated }, "aggregate keeps the total")
    check(t.files == 31, "merged files are still counted")
} else { check(false, "many scan produced a snapshot") }

// Unreadable folders are listed, the rest is still scanned.
let locked = base.appendingPathComponent("locked")
try write(locked.appendingPathComponent("ok.bin"), 100_000)
try write(locked.appendingPathComponent("secret/hidden.bin"), 100_000)
try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.appendingPathComponent("secret").path)
if let t = await scan(locked) {
    check(t.unreadable.map(\.lastPathComponent) == ["secret"], "unreadable folder is collected")
    check(find(t.root, "ok.bin") != nil, "readable files are still scanned")
} else { check(false, "locked scan produced a snapshot") }
try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.appendingPathComponent("secret").path)

// A flat folder is merged while it is walked (more names than one merge round), nothing is lost.
let flat = base.appendingPathComponent("flat")
try write(flat.appendingPathComponent("huge.bin"), 20_000_000)
try fm.createDirectory(at: flat, withIntermediateDirectories: true)
for i in 0..<5000 { fm.createFile(atPath: flat.appendingPathComponent("t\(i)").path, contents: Data([0x41])) }
if let t = await scan(flat) {
    let agg = t.root.children.first { $0.isSmallerItems }
    check(agg?.items == 5000, "5000 names in one folder merged into one aggregate (\(agg?.items ?? -1))")
    check(t.root.children.count == 2 && t.files == 5001, "flat folder shows the big file and the aggregate")
    check(t.root.allocated == t.root.children.reduce(0) { $0 + $1.allocated }, "flat folder keeps the total")
} else { check(false, "flat scan produced a snapshot") }

// Cancelling after the first snapshot of a walk under way ends the stream without a done snapshot.
let wide = base.appendingPathComponent("wide")
for i in 0..<3000 { try write(wide.appendingPathComponent("d\(i % 20)/f\(i).bin"), 1000) }
let cancelRun = await Task.detached { () -> (snapshots: Int, done: Bool) in
    var snapshots = 0
    var done = false
    for await t in DiskTree.scan(wide, reportInterval: 0) {
        if t.done { done = true }
        snapshots += 1
        if snapshots == 1 { withUnsafeCurrentTask { $0?.cancel() } }
    }
    return (snapshots, done)
}.value
check(cancelRun.snapshots >= 1, "a snapshot arrived before the cancel")
check(!cancelRun.done, "cancelled scan sends no final snapshot")

// A tree far deeper than the open-file limit (256): the scan finishes and the deepest file is there.
var deepURL = base.appendingPathComponent("deep")
for _ in 0..<300 { deepURL.appendPathComponent("d") }
try write(deepURL.appendingPathComponent("bottom.bin"), 5_000_000)
try write(base.appendingPathComponent("deep/top.bin"), 1_000_000)
if let t = await scan(base.appendingPathComponent("deep")) {
    check(t.done && t.folders == 300, "300-level tree: all folders counted (\(t.folders))")
    check(find(t.root, "bottom.bin") != nil, "300-level tree: the deepest file is kept")
    check(t.unreadable.isEmpty, "300-level tree: nothing unreadable")
} else { check(false, "deep scan produced a snapshot") }

// As deep as the path length allows (macOS: 1024 characters), a snapshot after every step: walking,
// summing and copying must not use the stack of the thread, also unoptimized (it is about 512 KB).
var deepest = base.appendingPathComponent("deepest")
let maxLevels = min(495, (1000 - deepest.path.utf8.count) / 2)
for _ in 0..<maxLevels { deepest.appendPathComponent("d") }
try write(deepest.appendingPathComponent("bottom.bin"), 5_000_000)
try write(base.appendingPathComponent("deepest/top.bin"), 1_000_000)
var deepestRun: (snapshots: Int, last: DiskTree?, sums: Bool) = (0, nil, true)
for await t in DiskTree.scan(base.appendingPathComponent("deepest"), reportInterval: 0) {
    deepestRun.snapshots += 1
    deepestRun.last = t
    deepestRun.sums = deepestRun.sums && t.root.allocated == t.root.children.reduce(0) { $0 + $1.allocated }
}
check(maxLevels >= 400, "the temporary folder allows a deep tree (\(maxLevels) levels)")
check(deepestRun.snapshots >= 2 && deepestRun.last?.done == true && deepestRun.last?.folders == maxLevels, "\(maxLevels)-level tree: scanned to the end (\(deepestRun.snapshots) snapshots)")
check(deepestRun.last.flatMap { find($0.root, "bottom.bin") } != nil, "\(maxLevels)-level tree: the deepest file is kept")
check(deepestRun.sums, "\(maxLevels)-level tree: every snapshot adds up at the top")

// The same tree and the same sums with 1, 4 and 8 readers (BAM-125): hard links in two folders, a flat
// folder, a deep chain, an unreadable folder.
do {
    let dir = base.appendingPathComponent("parallel")
    for i in 0..<300 { try write(dir.appendingPathComponent("a\(i % 11)/b\(i % 7)/f\(i).bin"), 3000 + i * 40) }
    try write(dir.appendingPathComponent("big/huge.bin"), 20_000_000)
    try write(dir.appendingPathComponent("links1/orig.bin"), 400_000)
    try fm.createDirectory(at: dir.appendingPathComponent("links2"), withIntermediateDirectories: true)
    try fm.linkItem(at: dir.appendingPathComponent("links1/orig.bin"), to: dir.appendingPathComponent("links2/other-name.bin"))
    try fm.linkItem(at: dir.appendingPathComponent("links1/orig.bin"), to: dir.appendingPathComponent("links1/third.bin"))
    try fm.createDirectory(at: dir.appendingPathComponent("wide"), withIntermediateDirectories: true)
    for i in 0..<4500 { fm.createFile(atPath: dir.appendingPathComponent("wide/t\(i)").path, contents: Data([0x41])) }
    for i in 0..<60 { try write(dir.appendingPathComponent("many/s\(i)/x.bin"), 100) }
    var chain = dir.appendingPathComponent("chain")
    for _ in 0..<150 { chain.appendPathComponent("d") }
    try write(chain.appendingPathComponent("bottom.bin"), 2_000_000)
    try write(dir.appendingPathComponent("locked/secret/hidden.bin"), 100)
    try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: dir.appendingPathComponent("locked/secret").path)
    defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.appendingPathComponent("locked/secret").path) }

    func adds(_ n: DiskNode) -> Bool {
        if n.isDirectory && n.allocated != n.children.reduce(0, { $0 + $1.allocated }) { return false }
        return n.children.allSatisfy(adds)
    }
    func run(_ n: Int) async -> (tree: DiskTree, bad: Int)? {
        var last: DiskTree?
        var bad = 0
        for await t in DiskTree.scan(dir, reportInterval: 0, workers: n) {
            if !adds(t.root) { bad += 1 }
            last = t
        }
        return last.map { ($0, bad) }
    }
    var runs: [(Int, DiskTree)] = []
    for n in [1, 4, 8] {
        if let r = await run(n) {
            runs.append((n, r.tree))
            check(r.tree.done && r.bad == 0, "\(n) readers: done, every snapshot adds up (\(r.bad) did not)")
        } else { check(false, "\(n) readers produced a tree") }
    }
    if let one = runs.first?.1 {
        check(one.unreadable.map(\.lastPathComponent) == ["secret"], "1 reader: the unreadable folder is listed")
        check(one.files == 300 + 1 + 3 + 4500 + 60 + 1, "1 reader: files counted (\(one.files))")
        check(one.root.files == one.files && one.root.folders == one.folders + 1, "1 reader: the top holds every file and folder")
        for (n, t) in runs.dropFirst() {
            check(t.root.allocated == one.root.allocated, "\(n) readers: the same total (\(t.root.allocated) and \(one.root.allocated))")
            check(t.files == one.files && t.folders == one.folders, "\(n) readers: the same counts (\(t.files), \(t.folders))")
            check(t.unreadable.map(\.lastPathComponent) == one.unreadable.map(\.lastPathComponent), "\(n) readers: the same unreadable folders")
            check(t.root.files == one.root.files && t.root.folders == one.root.folders, "\(n) readers: the same counts at the top")
            check(find(t.root, "bottom.bin") != nil && find(t.root, "huge.bin") != nil, "\(n) readers: the deep file and the big file are kept")
        }
        // The first name of a hard link to come is the one counted, which one differs; the space is the same.
        let fs = await sizeOf(dir)
        // FolderSize counts every name of a link, the map once: two names of the file are the difference.
        let linkSize = ["orig.bin", "third.bin", "other-name.bin"].compactMap { find(one.root, $0)?.allocated }.max() ?? 0
        check(linkSize > 0 && one.root.allocated == fs.allocated - 2 * linkSize, "1 reader: total equals FolderSize without the two extra link names (\(one.root.allocated) and \(fs.allocated))")
    }
    // Stopped in the middle with 8 readers: the loop ends.
    var seen = 0
    for await _ in DiskTree.scan(dir, reportInterval: 0, workers: 8) {
        seen += 1
        if seen == 1 { break }
    }
    check(seen == 1, "stopping the stream after the first snapshot ends the loop")
}

// A missing folder gives an empty, done tree rather than a crash.
if let t = await scan(base.appendingPathComponent("nope")) {
    check(t.done && t.root.allocated == 0, "missing folder gives an empty tree")
} else { check(false, "missing folder produced a snapshot") }

// The counts under the toolbar follow Move to Trash and Undo, with the numbers the scan counted.
do {
    let a = DiskNode(name: "a", allocated: 3, isDirectory: false, files: 1)
    let b = DiskNode(name: "b", allocated: 1, isDirectory: false, files: 1)
    // A merged tile of 3 items that were 2 files and a folder holding 10 files and 2 folders.
    let small = DiskNode(name: "", allocated: 1, isDirectory: false, isSmallerItems: true, items: 3, files: 12, folders: 3)
    let sub = DiskNode(name: "sub", allocated: 5, isDirectory: true, files: 14, folders: 4, children: [a, b, small])
    let root = DiskNode(name: "top", allocated: 6, isDirectory: true, files: 15, folders: 5, children: [sub, DiskNode(name: "c", allocated: 1, isDirectory: false, files: 1)])
    var tree = DiskTree(root: root, files: 15, folders: 4)
    var linked = DiskNode(name: "dir", allocated: 5, isDirectory: true, files: 2, folders: 1,
                          children: [DiskNode(name: "x", allocated: 5, isDirectory: false, files: 1),
                                     DiskNode(name: "x2", allocated: 0, isDirectory: false, isHardLink: true, files: 1)])
    check(linked.remove(at: ["x2"]).map { $0.counts.files == 1 } == true && linked.files == 1, "counts: a hard link name is one file")
    check(tree.remove(at: ["c"]) != nil && tree.files == 14 && tree.folders == 4, "counts: a file leaves the count")
    check(tree.remove(at: ["nope"]) == nil && tree.files == 14, "counts: a missing item changes nothing")
    let gone = tree.remove(at: ["sub"])
    check(gone != nil && tree.files == 0 && tree.folders == 0, "counts: a folder takes its files, folders and merged items out")
    check(tree.root.files == 0 && tree.root.folders == 1, "counts: the folders above give them up")
    check(tree.insert(gone!, under: []) && tree.files == 14 && tree.folders == 4 && tree.root.files == 14, "counts: Undo adds them again")
}

// A real scan: the counts kept in the nodes are the scan's own, also for merged tiles and hard links.
do {
    let dir = base.appendingPathComponent("counted")
    try write(dir.appendingPathComponent("huge.bin"), 100_000_000)
    for i in 0..<12 { try write(dir.appendingPathComponent("pruned/d\(i % 3)/f\(i).txt"), 100) }
    try write(dir.appendingPathComponent("mid/big.bin"), 3_000_000)
    for i in 0..<12 { try write(dir.appendingPathComponent("mid/sub/x\(i).txt"), 100) }
    try write(dir.appendingPathComponent("keep/orig.bin"), 5_000_000)
    try fm.linkItem(at: dir.appendingPathComponent("keep/orig.bin"), to: dir.appendingPathComponent("keep/second-name.bin"))
    if let t = await scan(dir) {
        let tiles = t.root.children.filter(\.isSmallerItems)
        check(!tiles.isEmpty, "counted scan: small folders are merged into a tile")
        check(t.root.files == t.files && t.root.folders == t.folders + 1, "counted scan: the top holds all the files (\(t.root.files) of \(t.files)) and folders (\(t.root.folders) of \(t.folders) + itself)")
        check(t.files == 28 && t.folders == 7, "counted scan: files and folders as walked (\(t.files), \(t.folders))")
        var tree = t
        for path in [["mid"], ["keep", "second-name.bin"], ["keep"], ["huge.bin"]] {
            let before = (tree.files, tree.folders)
            if let node = tree.remove(at: path) {
                check(tree.files == before.0 - node.files && tree.folders == before.1 - node.folders && tree.files == tree.root.files && tree.folders == tree.root.folders - 1,
                      "counted scan: \(path.joined(separator: "/")) leaves the counts as scanned (\(tree.files), \(tree.folders))")
                check(tree.insert(node, under: Array(path.dropLast())) && (tree.files, tree.folders) == before, "counted scan: Undo of \(path.joined(separator: "/")) restores them")
                if path == ["mid"] { check(node.files == 13 && node.folders == 2, "counted scan: a folder holds what was merged below it (\(node.files), \(node.folders))") }
            } else if path == ["keep", "second-name.bin"] {
                // The second name has no size, so it is only in the tile of its folder.
                check(find(t.root, "second-name.bin") == nil, "counted scan: a hard link name is only in a tile")
            } else { check(false, "counted scan: \(path) is in the tree") }
        }
        check(t.root.files == 28, "counted scan: the hard link name is one of the files")
    } else { check(false, "counted scan produced a tree") }
}

// Taking an item out of the map and putting it back (Move to Trash, then Undo).
do {
    let file = DiskNode(name: "big.bin", allocated: 300, isDirectory: false)
    let other = DiskNode(name: "other.bin", allocated: 100, isDirectory: false)
    let sub = DiskNode(name: "sub", allocated: 400, isDirectory: true, children: [file, other])
    let small = DiskNode(name: "", allocated: 5, isDirectory: false, isSmallerItems: true, items: 3)
    var root = DiskNode(name: "top", allocated: 405, isDirectory: true, children: [sub, small])
    check(root.remove(at: ["nope"]) == nil && root.allocated == 405, "remove: a missing item changes nothing")
    check(root.remove(at: []) == nil, "remove: an empty path removes nothing")
    let removed = root.remove(at: ["sub", "big.bin"])
    check(removed == file, "remove: returns the item")
    check(root.allocated == 105 && root.node(at: ["sub"])?.allocated == 100, "remove: every folder above gives up the size")
    check(root.node(at: ["sub", "big.bin"]) == nil, "remove: the item is gone")
    check(root.insert(file, under: ["sub"]), "insert: back under its folder")
    check(root.allocated == 405 && root.node(at: ["sub"])?.allocated == 400, "insert: sizes are restored")
    check(root.node(at: ["sub"])?.children.map(\.name) == ["big.bin", "other.bin"], "insert: kept largest first")
    check(!root.insert(file, under: ["sub"]) && root.allocated == 405, "insert: the same name twice is refused")
    check(!root.insert(file, under: ["gone"]) && root.allocated == 405, "insert: a missing folder is refused")
    let folder = root.remove(at: ["sub"])
    check(folder?.children.count == 2 && root.allocated == 5, "remove: a folder takes its content along")
    check(root.insert(folder!, under: []) && root.children.map(\.name) == ["sub", ""], "insert: a folder goes back before the smaller-items tile")
}

// Every snapshot, also one in the middle of a walk and the last one kept after a cancel, adds up on each
// level (folder = its items, root = total) and no item is larger than the whole.
func adds(_ n: DiskNode) -> Bool {
    if n.isDirectory && n.allocated != n.children.reduce(0, { $0 + $1.allocated }) { return false }
    return n.children.allSatisfy(adds)
}
let nested = base.appendingPathComponent("nested")
for i in 0..<400 { try write(nested.appendingPathComponent("a\(i % 7)/b\(i % 5)/c\(i % 3)/f\(i).bin"), 2000 + i * 50) }
try write(nested.appendingPathComponent("a0/big/huge.bin"), 30_000_000)
let total = await sizeOf(nested).allocated
// A scan nobody cancels: every snapshot adds up, the last one is done and its root equals the total.
let whole = await Task.detached { () -> (bad: Int, over: Int, last: DiskTree?) in
    var bad = 0, over = 0
    var last: DiskTree?
    for await t in DiskTree.scan(nested, reportInterval: 0) {
        if !adds(t.root) { bad += 1 }
        if t.root.children.contains(where: { $0.allocated > t.root.allocated }) { over += 1 }
        last = t
    }
    return (bad, over, last)
}.value
check(whole.bad == 0 && whole.over == 0, "every snapshot adds up and no item is above the whole (\(whole.bad), \(whole.over))")
if let last = whole.last {
    check(last.done && last.root.allocated == total && adds(last.root), "an uncancelled scan ends with a done snapshot whose root equals the total (\(last.root.allocated) of \(total))")
} else { check(false, "the uncancelled scan produced a snapshot") }

// A scan cancelled at its first snapshot: the task is cancelled, the loop ends and every snapshot it
// delivered adds up. Whether the last one is done is not checked: a fast scan can already have it queued.
let cut = await Task.detached { () -> (snapshots: Int, cancelled: Bool, bad: Int, over: Int, lastRoot: Int64) in
    var snapshots = 0, bad = 0, over = 0
    var lastRoot: Int64 = -1
    var cancelled = false
    for await t in DiskTree.scan(nested, reportInterval: 0) {
        snapshots += 1
        if !adds(t.root) { bad += 1 }
        if t.root.children.contains(where: { $0.allocated > t.root.allocated }) { over += 1 }
        lastRoot = t.root.allocated
        if snapshots == 1 { withUnsafeCurrentTask { $0?.cancel() }; cancelled = Task.isCancelled }
    }
    return (snapshots, cancelled, bad, over, lastRoot)
}.value
check(cut.cancelled, "the scan task was cancelled at the first snapshot")
check(cut.snapshots >= 1, "the cancelled scan delivered a snapshot and its loop ended (\(cut.snapshots))")
check(cut.bad == 0 && cut.over == 0, "every snapshot of the cancelled scan adds up (\(cut.bad), \(cut.over))")
check(cut.lastRoot >= 0 && cut.lastRoot <= total, "the last snapshot is part of the total (\(cut.lastRoot) of \(total))")

// Move to Trash looks at the disk again (BAM-110): a folder in a file's place, a link in a folder's
// place and a link above the item are not what the map shows.
do {
    let fm = FileManager.default
    let base = base.appendingPathComponent("difference")   // inside the test folder, removed with it
    try fm.createDirectory(at: base.appendingPathComponent("top/dir"), withIntermediateDirectories: true)
    try fm.createDirectory(at: base.appendingPathComponent("elsewhere/inner"), withIntermediateDirectories: true)
    try Data("x".utf8).write(to: base.appendingPathComponent("top/file"))
    try Data("y".utf8).write(to: base.appendingPathComponent("elsewhere/inner/file"))
    let top = base.appendingPathComponent("top")
    check(!DiskNode.differsOnDisk(root: top, path: ["file"], isDirectory: false), "unchanged file is fine")
    check(!DiskNode.differsOnDisk(root: top, path: ["dir"], isDirectory: true), "unchanged folder is fine")
    check(!DiskNode.differsOnDisk(root: top, path: ["gone"], isDirectory: false), "an item that is gone is left to the Trash")
    check(DiskNode.differsOnDisk(root: top, path: ["dir"], isDirectory: false), "a folder where the map has a file")
    try fm.createSymbolicLink(at: top.appendingPathComponent("link"), withDestinationURL: base.appendingPathComponent("elsewhere/inner"))
    check(DiskNode.differsOnDisk(root: top, path: ["link"], isDirectory: true), "a link where the map has a folder")
    check(!DiskNode.differsOnDisk(root: top, path: ["link"], isDirectory: false), "a link the map shows as a file is fine")
    check(DiskNode.differsOnDisk(root: top, path: ["link", "file"], isDirectory: false), "a folder above became a link")
    try? fm.removeItem(at: base)
}

if failures > 0 { print("\(failures) failed"); exit(1) }
print("all passed")
