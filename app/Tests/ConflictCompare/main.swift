import Foundation

// Run with scripts/test.sh. Compiled together with app/Sources/ConflictCompare.swift only.

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

let url = URL(fileURLWithPath: "/tmp/a.txt")
let t0 = Date(timeIntervalSince1970: 1_700_000_000)
func side(_ size: Int64?, _ date: Date?) -> ConflictSide { ConflictSide(url: url, size: size, modified: date) }

do {
    let v = ConflictVerdict(incoming: side(4_000, t0.addingTimeInterval(3600)), existing: side(3_000, t0))
    check(v.newer == .incoming && v.larger == .incoming, "bigger and newer incoming is marked on both counts")
    check(!v.sameDate && !v.sameSize, "different items are not the same")
}
do {
    let v = ConflictVerdict(incoming: side(1_000, t0), existing: side(3_000, t0.addingTimeInterval(60)))
    check(v.newer == .existing && v.larger == .existing, "bigger and newer existing")
}
do {
    let v = ConflictVerdict(incoming: side(1_000, t0.addingTimeInterval(10)), existing: side(3_000, t0))
    check(v.newer == .incoming && v.larger == .existing, "newer and larger can be different items")
}
do {
    let v = ConflictVerdict(incoming: side(5, t0.addingTimeInterval(2)), existing: side(5, t0))
    check(v.sameDate && v.newer == nil, "two seconds apart is the same date (FAT, FTP)")
    check(v.sameSize && v.larger == nil, "equal sizes are the same size")
}
do {
    let v = ConflictVerdict(incoming: side(5, t0.addingTimeInterval(3)), existing: side(5, t0))
    check(v.newer == .incoming && !v.sameDate, "three seconds apart is newer")
}
do {
    let v = ConflictVerdict(incoming: side(nil, nil), existing: side(3_000, t0))
    check(v.newer == nil && v.larger == nil && !v.sameDate && !v.sameSize, "a server that gives no size or date marks nothing")
}

do {
    let newer = side(5, t0.addingTimeInterval(60)), older = side(5, t0), same = side(5, t0.addingTimeInterval(2))
    check(ConflictRule.replaceOlder.outcome(incoming: newer, existing: older) == .replace, "replace older: a newer incoming replaces")
    check(ConflictRule.replaceOlder.outcome(incoming: older, existing: newer) == .skip, "replace older: an older incoming is skipped")
    check(ConflictRule.replaceOlder.outcome(incoming: same, existing: older) == .skip, "replace older: the same date (2 s) is skipped")
    check(ConflictRule.replaceOlder.outcome(incoming: side(5, nil), existing: older) == nil, "replace older: no date, ask")
    check(ConflictRule.skipSame.outcome(incoming: same, existing: older) == .skip, "skip same: size and date alike (2 s)")
    check(ConflictRule.skipSame.outcome(incoming: side(6, t0), existing: older) == nil, "skip same: another size is asked")
    check(ConflictRule.skipSame.outcome(incoming: newer, existing: older) == nil, "skip same: another date is asked")
    check(ConflictRule.skipSame.outcome(incoming: side(nil, nil), existing: side(nil, nil)) == nil, "skip same: nothing known is asked")
}

// A real folder: size and count cover all levels; a file reports its own.
do {
    let fm = FileManager.default
    // TMPDIR first: inside the waker's sandbox only that one is writable.
    let tmp = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0) } ?? fm.temporaryDirectory
    let root = tmp.appendingPathComponent("conflict-compare-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: root) }
    let sub = root.appendingPathComponent("sub")
    try fm.createDirectory(at: sub, withIntermediateDirectories: true)
    try Data(count: 100).write(to: root.appendingPathComponent("a"))
    try Data(count: 50).write(to: sub.appendingPathComponent("b"))
    let folder = ConflictSide.local(root)
    check(folder.isDirectory && folder.itemCount == 3 && folder.size == 150, "folder: 3 items (a, sub, sub/b), 150 bytes")
    let file = ConflictSide.local(root.appendingPathComponent("a"))
    check(!file.isDirectory && file.size == 100 && file.modified != nil && file.itemCount == nil, "file: size and date, no count")
    let capped = ConflictSide.local(root, itemLimit: 2)
    check(capped.partial && capped.itemCount == 2, "walk stops at the item limit and says so")
    let stopped = ConflictSide.local(root, isCancelled: { true })
    check(stopped.partial && stopped.itemCount == 0, "walk stops when cancelled")
    check(!folder.partial, "a small folder is counted in full")
    check(ConflictSide.local(root, deep: false).itemCount == nil, "shallow side does not walk")
} catch {
    check(false, "folder fixture: \(error)")
}

if failures > 0 { print("\(failures) failed"); exit(1) }
print("all passed")
