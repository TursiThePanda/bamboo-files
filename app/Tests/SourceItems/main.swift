import Foundation

// Run with scripts/test.sh. Compiled together with app/Sources/SourceItems.swift only.
// The end of a move: only what arrived leaves the source.

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}
nonisolated(unsafe) let fm = FileManager.default   // the tests run on one thread
let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory())
    .appendingPathComponent("bamboo-sourceitems-\(UUID().uuidString)")
try fm.createDirectory(at: root, withIntermediateDirectories: true)

func make(_ base: URL, files: [String], folders: [String] = [], links: [String: String] = [:]) throws {
    try fm.createDirectory(at: base, withIntermediateDirectories: true)
    for f in folders { try fm.createDirectory(at: base.appendingPathComponent(f), withIntermediateDirectories: true) }
    for f in files {
        let url = base.appendingPathComponent(f)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
    }
    for (link, target) in links { try fm.createSymbolicLink(atPath: base.appendingPathComponent(link).path, withDestinationPath: target) }
}
func tree(_ base: URL) -> [String] { ((try? fm.subpathsOfDirectory(atPath: base.path)) ?? []).sorted() }

// Everything arrived: the folder goes, whole.
do {
    let src = root.appendingPathComponent("all/src"), dst = root.appendingPathComponent("all/dst")
    try make(src, files: ["a.txt", "sub/b.txt"], folders: ["empty"])
    try make(dst, files: ["a.txt", "sub/b.txt"], folders: ["empty"])
    try SourceItems.compare(src, with: dst).takeAway(from: LocalSource())
    check(!SourceItems.isThere(src), "a folder that arrived whole is taken away")
}

// A link was left out (a phone, #3): it stays with the folders above it, and the message names it.
do {
    let src = root.appendingPathComponent("link/src"), dst = root.appendingPathComponent("link/dst")
    try make(src, files: ["a.txt", "sub/b.txt", "other/c.txt"], links: ["sub/shortcut": "/nowhere"])
    try make(dst, files: ["a.txt", "sub/b.txt", "other/c.txt"])
    var text = ""
    do { try SourceItems.compare(src, with: dst).takeAway(from: LocalSource()) } catch { text = error.localizedDescription }
    check(tree(src) == ["sub", "sub/shortcut"], "a skipped link stays, what arrived is gone (\(tree(src)))")
    check(text.contains("shortcut"), "the message names the link (\(text))")
}

// A file that is not at the destination stays.
do {
    let src = root.appendingPathComponent("miss/src"), dst = root.appendingPathComponent("miss/dst")
    try make(src, files: ["a.txt", "b.txt"])
    try make(dst, files: ["a.txt"])
    do { try SourceItems.compare(src, with: dst).takeAway(from: LocalSource()); check(false, "a missing file is an error") } catch {}
    check(tree(src) == ["b.txt"], "a file that did not arrive stays")
}

// Something nobody listed (put in meanwhile, or a name the server's listing leaves out).
do {
    let src = root.appendingPathComponent("late/src")
    try make(src, files: ["a.txt", "late.txt"])
    var items = SourceItems()
    items.arrived(folder: src.path)
    items.arrived(file: src.appendingPathComponent("a.txt").path)
    var notEmptied = false
    do { try items.takeAway(from: LocalSource()) } catch { notEmptied = error is SourceItems.NotEmptied }
    check(notEmptied && tree(src) == ["late.txt"], "an item that was not copied is never removed with the folder")
}

// Copied through a link to a folder: the link goes, the folder it leads to stays.
do {
    let src = root.appendingPathComponent("through/src"), real = root.appendingPathComponent("through/real")
    try make(real, files: ["x.txt"])
    try make(src, files: [], links: ["l": real.path])
    let link = src.appendingPathComponent("l").path
    var inside = SourceItems()
    inside.arrived(folder: link); inside.arrived(file: link + "/x.txt")
    var items = SourceItems()
    items.arrived(folder: src.path)
    items.add(inside, through: link)
    try items.takeAway(from: LocalSource())
    check(!SourceItems.isThere(src) && tree(real) == ["x.txt"], "a link to a folder goes, its target is untouched")
}

check(SourceItems.names((1...10).map { "/a/\($0)" }) == "1, 2, 3, 4, 5, 6, 7, 8, …", "a long list of names is cut")

try? fm.removeItem(at: root)
if failures > 0 { print("\(failures) FAILED"); exit(1) }
print("all SourceItems tests passed")
