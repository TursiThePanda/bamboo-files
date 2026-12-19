import Foundation

// Run with scripts/test.sh. Compiled together with app/Sources/FolderWalk.swift, FolderSize.swift and DiskTree.swift.

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

nonisolated(unsafe) let fm = FileManager.default   // the tests run on one thread
let base = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory()).appendingPathComponent("bamboo-disktree-\(UUID().uuidString)")
try fm.createDirectory(at: base, withIntermediateDirectories: true)
defer {
    // The locked test folder has to be readable again before it can be removed.
    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: base.appendingPathComponent("locked/secret").path)
    try? fm.removeItem(at: base)
}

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

// A missing folder gives an empty, done tree rather than a crash.
if let t = await scan(base.appendingPathComponent("nope")) {
    check(t.done && t.root.allocated == 0, "missing folder gives an empty tree")
} else { check(false, "missing folder produced a snapshot") }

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
let sums = await Task.detached { () -> (snapshots: Int, bad: Int, over: Int, lastOK: Bool, lastDone: Bool, lastRoot: Int64) in
    var snapshots = 0, bad = 0, over = 0
    var last: DiskTree?
    for await t in DiskTree.scan(nested, reportInterval: 0) {
        snapshots += 1
        if !adds(t.root) { bad += 1 }
        if t.root.children.contains(where: { $0.allocated > t.root.allocated }) { over += 1 }
        last = t
        if snapshots == 5 { withUnsafeCurrentTask { $0?.cancel() } }
    }
    return (snapshots, bad, over, last.map { adds($0.root) } ?? false, last?.done ?? false, last?.root.allocated ?? -1)
}.value
// The cancel only happens at the fifth snapshot: fewer would pass without testing it. After it the
// stream ends without the final (done) snapshot.
check(sums.snapshots == 5, "the scan was cancelled at the fifth snapshot and delivered no more (\(sums.snapshots))")
check(!sums.lastDone, "a cancelled scan ends without a final snapshot")
check(sums.bad == 0, "every snapshot adds up on each level (\(sums.bad) did not)")
check(sums.over == 0 && sums.lastOK, "no item above the whole; the snapshot kept after a cancel adds up")
check(sums.lastRoot >= 0 && sums.lastRoot <= total, "the last snapshot is part of the total (\(sums.lastRoot) of \(total))")
if let whole = await scan(nested) {
    check(whole.done && whole.root.allocated == total && adds(whole.root), "an uncancelled scan ends with the root equal to the total (\(whole.root.allocated) of \(total))")
} else { check(false, "the uncancelled scan produced a snapshot") }


if failures > 0 { print("\(failures) failed"); exit(1) }
print("all passed")
