import Foundation

// Batch renames that take each other's names (#104): the result, how many items ever stand under a hidden
// name, and what the next start makes of a crash in the middle.

nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok   \(what)" : "FAIL \(what)"); if !ok { failures += 1 } }

nonisolated(unsafe) let fm = FileManager.default   // the tests run on one thread
let root = fm.temporaryDirectory.appendingPathComponent("bamboo-batch-\(UUID().uuidString)")
let notes = root.appendingPathComponent("notes")
defer { try? fm.removeItem(at: root) }
func folder(_ name: String, _ files: [String]) -> URL {
    let d = root.appendingPathComponent(name)
    try? fm.createDirectory(at: d, withIntermediateDirectories: true)
    for f in files { try? Data(f.utf8).write(to: d.appendingPathComponent(f)) }
    return d
}
func content(_ d: URL) -> [String: String] {
    var out: [String: String] = [:]
    for n in (try? fm.contentsOfDirectory(atPath: d.path)) ?? [] { out[n] = (try? String(contentsOf: d.appendingPathComponent(n), encoding: .utf8)) ?? "?" }
    return out
}
func run(_ d: URL, _ names: [(String, String)]) -> BatchMove.Result {
    BatchMove.run(names.map { BatchMove.Pair(from: d.appendingPathComponent($0.0), to: d.appendingPathComponent($0.1)) }, notes: notes)
}
func noNotes() -> Bool { ((try? fm.contentsOfDirectory(atPath: notes.path)) ?? []).isEmpty }

var d = folder("shift", (1...50).map { "f\($0)" })
try? fm.removeItem(at: notes)
var r = run(d, (1...50).map { ("f\($0)", "f\($0 + 1)") })
check(r.done.count == 50 && content(d) == Dictionary(uniqueKeysWithValues: (1...50).map { ("f\($0 + 1)", "f\($0)") }), "a shift up")
check(!fm.fileExists(atPath: notes.path), "and nothing stepped aside for it")

d = folder("circles", ["a", "b", "c", "x", "y", "z", "free"])
r = run(d, [("a", "b"), ("b", "c"), ("c", "a"), ("x", "y"), ("y", "x"), ("z", "Z"), ("free", "gone")])
check(r.done.count == 7 && content(d) == ["b": "a", "c": "b", "a": "c", "y": "x", "x": "y", "Z": "z", "gone": "free"], "two circles, a change of case, an ordinary one: \(content(d))")
check(noNotes(), "no note is left")

d = folder("taken", ["a", "b", "other"])
r = run(d, [("a", "b"), ("b", "other")])
check(r.done.isEmpty && content(d) == ["a": "a", "b": "b", "other": "other"], "a name taken from outside: both keep their own")
r = run(d, [("missing", "new"), ("a", "missing")])
check(r.done == [1] && content(d)["missing"] == "a", "an item that is gone does not hold its name")

// A crash while one item is aside: what `run` had done by then, by hand.
d = folder("crash", ["b"])
let temp = d.appendingPathComponent(".bamboo-rename-X"), a = d.appendingPathComponent("a")
try? Data("a".utf8).write(to: temp)
_ = ParkedItem(temp, belongsAt: a, notes: notes)
func left() -> [URL] { (try? fm.contentsOfDirectory(at: notes, includingPropertiesForKeys: nil)) ?? [] }
check(left().count == 1, "the note is there")
ParkedItem.restore(left())
check(content(d) == ["a": "a", "b": "b"] && noNotes(), "the next start gives the name back")

try? fm.moveItem(at: a, to: temp); try? Data("new".utf8).write(to: a)
_ = ParkedItem(temp, belongsAt: a, notes: notes)
ParkedItem.restore(left())
check(content(d) == ["a": "new", "a 2": "a", "b": "b"] && noNotes(), "the name is taken: a free one beside it")

_ = ParkedItem(root.appendingPathComponent("no disk/.bamboo-rename-Y"), belongsAt: root.appendingPathComponent("no disk/y"), notes: notes)
ParkedItem.restore(left())
check(left().count == 1, "a disk that is not connected keeps its note")

check(!RenameWork.shared.isWorking, "nothing is at work any more")
print(failures == 0 ? "all BatchMove tests passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
