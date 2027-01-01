import Foundation

// Run with scripts/test.sh. Compiled with app/Sources/SourceRecord.swift and SourceItems.swift.
// The end of a move to another disk (#115): only what was copied leaves the source.

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}
nonisolated(unsafe) let fm = FileManager.default   // the tests run on one thread
let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory())
    .appendingPathComponent("bamboo-sourcerecord-\(UUID().uuidString)")
try fm.createDirectory(at: root, withIntermediateDirectories: true)
atexit { try? fm.removeItem(at: root) }

func write(_ text: String, _ url: URL) throws {
    try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: url)
}
/// Every path under `base`. Read with readdir: FileManager does not list "._" files.
func tree(_ base: URL, _ under: String = "") -> [String] {
    guard let stream = opendir(base.path + "/" + under) else { return [] }
    defer { closedir(stream) }
    var out: [String] = []
    while let entry = readdir(stream) {
        let name = withUnsafePointer(to: &entry.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: 1024) { String(cString: $0) } }
        if name == "." || name == ".." { continue }
        out.append(under + name)
        if entry.pointee.d_type == DT_DIR { out += tree(base, under + name + "/") }
    }
    return out.sorted()
}

/// A move: `during` runs while the copy is being made (after it read everything), `before` prepares the source.
func move(_ name: String, links: Bool = true, linksLeftOut: Bool = false, dates: Bool = true, before: (URL) throws -> Void,
          during: (_ src: URL, _ dst: URL) throws -> Void = { _, _ in }) throws -> (src: URL, dst: URL, error: Error?) {
    let src = root.appendingPathComponent("\(name)/src"), dst = root.appendingPathComponent("\(name)/dst")
    try fm.createDirectory(at: src, withIntermediateDirectories: true)
    try before(src)
    let record = SourceRecord(src, dates: dates)
    try fm.copyItem(at: src, to: dst)
    try during(src, dst)
    do { try record.takeAway(src, arrivedAt: dst, linksLeftOut: linksLeftOut); return (src, dst, nil) } catch { return (src, dst, error) }
}

let plain = try move("plain", before: { src in
    try write("a", src.appendingPathComponent("a.txt"))
    try write("b", src.appendingPathComponent("sub/b.txt"))
    try fm.createDirectory(at: src.appendingPathComponent("empty"), withIntermediateDirectories: true)
    try fm.createSymbolicLink(atPath: src.appendingPathComponent("link").path, withDestinationPath: "a.txt")
    try fm.createSymbolicLink(atPath: src.appendingPathComponent("dangling").path, withDestinationPath: "/nowhere")
})
check(plain.error == nil && !SourceItems.isThere(plain.src), "a folder that arrived whole goes, with its links and empty folders (\(tree(plain.src)))")
check(tree(plain.dst).count == 6, "the copy is untouched")

let added = try move("added", before: { try write("a", $0.appendingPathComponent("a.txt")); try write("b", $0.appendingPathComponent("sub/b.txt")) },
                     during: { src, _ in try write("new", src.appendingPathComponent("sub/late.txt")) })
check(tree(added.src) == ["sub", "sub/late.txt"], "a file added during the copy stays, the rest goes (\(tree(added.src)))")
check(added.error is SourceRecord.Changed && added.error!.localizedDescription.contains("late.txt"), "it is named (\(String(describing: added.error?.localizedDescription)))")

let changed = try move("changed", before: { try write("old", $0.appendingPathComponent("a.txt")); try write("b", $0.appendingPathComponent("b.txt")) },
                       during: { src, _ in try write("newer text", src.appendingPathComponent("a.txt")) })
check(tree(changed.src) == ["a.txt"] && (try? String(contentsOf: changed.src.appendingPathComponent("a.txt"), encoding: .utf8)) == "newer text",
      "a file changed during the copy stays as it is now")

let sameSize = try move("samesize", before: { try write("old", $0.appendingPathComponent("a.txt")) }, during: { src, _ in
    let file = src.appendingPathComponent("a.txt")
    try write("new", file)
    try fm.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: file.path)
})
check(tree(sameSize.src) == ["a.txt"], "a change that keeps the size is seen by its date")

let phone = try move("phone", dates: false, before: { try write("old", $0.appendingPathComponent("a.txt")) }, during: { src, _ in
    try fm.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: src.appendingPathComponent("a.txt").path)
})
check(phone.error == nil && !SourceItems.isThere(phone.src), "without dates only the size counts")

let folder = try move("newfolder", before: { try write("a", $0.appendingPathComponent("a.txt")) },
                      during: { src, _ in try fm.createDirectory(at: src.appendingPathComponent("made"), withIntermediateDirectories: true) })
check(tree(folder.src) == ["made"], "a folder made during the copy stays")

let look = try move("dsstore", before: { try write("a", $0.appendingPathComponent("a.txt")) },
                    during: { src, _ in try write("finder", src.appendingPathComponent(".DS_Store")) })
check(look.error == nil && !SourceItems.isThere(look.src), "a .DS_Store that Finder wrote meanwhile holds nothing up")

let missing = try move("missing", before: { try write("a", $0.appendingPathComponent("a.txt")); try write("b", $0.appendingPathComponent("b.txt")) },
                       during: { _, dst in try fm.removeItem(at: dst.appendingPathComponent("b.txt")) })
check(tree(missing.src) == ["b.txt"] && missing.error is SourceItems.Stayed, "a file that is not at the destination stays")

let pair = try move("pair", before: { src in
    for name in ["a.txt", "._a.txt", "._alone", "sub/._b.txt"] { try write("x", src.appendingPathComponent(name)) }
})
check(tree(pair.dst).contains("._alone") && pair.error == nil && !SourceItems.isThere(pair.src), "._ files that were copied go with the rest (\(tree(pair.src)))")

let dots = try move("dots", before: { try write("a", $0.appendingPathComponent("a.txt")); try write("own", $0.appendingPathComponent("._a.txt")) },
                    during: { _, dst in try fm.removeItem(at: dst.appendingPathComponent("._a.txt")) })
check(tree(dots.src) == ["._a.txt"] && dots.error is SourceItems.Stayed, "a file called ._name that did not arrive stays (\(tree(dots.src)))")

// A phone holds no links (#3): they stay, with the folders above them, and the message names them.
let left = try move("linksleft", linksLeftOut: true, before: { src in
    try write("a", src.appendingPathComponent("a.txt"))
    try write("b", src.appendingPathComponent("sub/b.txt"))
    try write("c", src.appendingPathComponent("other/c.txt"))
    try fm.createSymbolicLink(atPath: src.appendingPathComponent("sub/shortcut").path, withDestinationPath: "/nowhere")
}, during: { _, dst in try fm.removeItem(at: dst.appendingPathComponent("sub/shortcut")) })
check(tree(left.src) == ["sub", "sub/shortcut"], "a link that was left out stays, what arrived is gone (\(tree(left.src)))")
check(left.error is SourceItems.Stayed && left.error!.localizedDescription.contains("shortcut"), "the message names the link")

// A locked file cannot be removed: that is a failure of its own, and the rest goes.
let locked = try move("locked", before: { try write("a", $0.appendingPathComponent("a.txt")); try write("b", $0.appendingPathComponent("b.txt")) },
                      during: { src, _ in chflags(src.appendingPathComponent("a.txt").path, UInt32(UF_IMMUTABLE)) })
check(tree(locked.src) == ["a.txt"] && !(locked.error is SourceRecord.Changed) && locked.error?.localizedDescription.contains("a.txt") == true,
      "a locked file stays and is named (\(String(describing: locked.error?.localizedDescription)))")
chflags(locked.src.appendingPathComponent("a.txt").path, 0)

// One file, not a folder.
do {
    let src = root.appendingPathComponent("one.txt"), dst = root.appendingPathComponent("one-copy.txt")
    try write("x", src)
    let record = SourceRecord(src)
    try fm.copyItem(at: src, to: dst)
    try record.takeAway(src, arrivedAt: dst)
    check(!SourceItems.isThere(src) && SourceItems.isThere(dst), "a single file goes")
}

exit(failures == 0 ? 0 : 1)
