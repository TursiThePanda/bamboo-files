import Foundation

// Run with scripts/test.sh. The places of trashed items and moving them back (#23).

nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}
let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent("put-back-\(UUID().uuidString)")
let trash = root.appendingPathComponent("trash"), home = root.appendingPathComponent("home")
func write(_ url: URL, _ text: String) { try? text.write(to: url, atomically: false, encoding: .utf8) }
func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
func failed(_ result: Result<URL, PutBack.Failure>, _ test: (PutBack.Failure) -> Bool) -> Bool {
    if case .failure(let why) = result { return test(why) }
    return false
}
try fm.createDirectory(at: trash, withIntermediateDirectories: true)
try fm.createDirectory(at: home, withIntermediateDirectories: true)
let list = root.appendingPathComponent("support/list.json")
let store = PutBack(file: list)

let a = home.appendingPathComponent("a.txt"), inTrash = trash.appendingPathComponent("a 2.txt")
write(inTrash, "a")
check(!store.knows(inTrash), "an item trashed by another app is not known")
check(failed(store.restore(inTrash)) { if case .unknown = $0 { true } else { false } }, "and is not moved")
store.remember([(from: a, trashed: inTrash)])
check(store.knows(inTrash), "a trashed item is known")

store.finishSaving()
let next = PutBack(file: list)
check(next.knows(inTrash), "also after a restart")

write(a, "other")
check(failed(next.restore(inTrash)) { if case .taken = $0 { true } else { false } }, "a taken name is refused")
check(read(a) == "other" && read(inTrash) == "a", "and both files stay as they were")
try fm.removeItem(at: a)
if case .success(let to) = next.restore(inTrash) { check(to.path == a.path && read(a) == "a" && !fm.fileExists(atPath: inTrash.path), "the item goes back under its own name") }
else { check(false, "the item goes back under its own name") }

// Undo of that puts it into the Trash again.
try fm.moveItem(at: a, to: inTrash)
if case .success = next.restore(inTrash) { check(read(a) == "a", "it can go back a second time") } else { check(false, "it can go back a second time") }

write(inTrash, "someone else's")
check(failed(next.restore(inTrash)) { if case .unknown = $0 { true } else { false } }, "another file under the same name in the Trash is not moved")
check(read(inTrash) == "someone else's", "and stays")

let deep = home.appendingPathComponent("sub/b.txt"), b = trash.appendingPathComponent("b.txt")
write(b, "b")
next.remember([(from: deep, trashed: b)])
check(failed(next.restore(b)) { if case .folderMissing = $0 { true } else { false } }, "a missing folder is told")
check(read(b) == "b", "and the item stays in the Trash")
next.forget([b])
check(!next.knows(b), "an item deleted for good is forgotten")

try? fm.removeItem(at: root)
if failures > 0 { print("\(failures) failed"); exit(1) }
print("put back: all passed")
