import Foundation

// Run with scripts/test.sh. Compiled together with app/Sources/SavedList.swift only.

enum Kind: String, Codable { case smb, sftp }
struct Entry: Codable, Equatable {
    var name: String
    var kind: Kind
}

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

// One name for every run: macOS writes the file again after the test has removed it (#83).
let suite = "cz.red-panda.bamboo.tests.SavedList"
UserDefaults.standard.removePersistentDomain(forName: suite)
nonisolated(unsafe) let defaults = UserDefaults(suiteName: suite)!
/// exit() skips defer, so the test domain and its file are removed here before exiting.
func cleanUp() {
    defaults.removePersistentDomain(forName: suite)
    let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Preferences/\(suite).plist")
    try? FileManager.default.removeItem(at: file)
}

// A good list loads whole and leaves no backup.
let good = try JSONEncoder().encode([Entry(name: "NAS", kind: .smb), Entry(name: "Pi", kind: .sftp)])
defaults.set(good, forKey: "servers")
check(SavedList.load(Entry.self, key: "servers", defaults: defaults) == [Entry(name: "NAS", kind: .smb), Entry(name: "Pi", kind: .sftp)], "good list loads whole")
check(defaults.data(forKey: "servers.backup") == nil, "good list makes no backup")

// One entry a newer or older build cannot read must not take the others with it.
let mixed = Data(#"[{"name":"NAS","kind":"smb"},{"name":"Bucket","kind":"s4"},{"name":"Pi","kind":"sftp"}]"#.utf8)
defaults.set(mixed, forKey: "servers")
check(SavedList.load(Entry.self, key: "servers", defaults: defaults) == [Entry(name: "NAS", kind: .smb), Entry(name: "Pi", kind: .sftp)], "bad entry is skipped, the rest load")
check(defaults.data(forKey: "servers.backup") == mixed, "list with a bad entry is backed up")

// A second failure keeps the first backup.
let garbage = Data("not json".utf8)
defaults.set(garbage, forKey: "servers")
check(SavedList.load(Entry.self, key: "servers", defaults: defaults) == nil, "unreadable data loads as nil")
check(defaults.data(forKey: "servers.backup") == mixed, "first backup is not replaced")

// Unreadable data is backed up when there is no backup yet.
defaults.set(garbage, forKey: "favorites")
_ = SavedList.load(Entry.self, key: "favorites", defaults: defaults)
check(defaults.data(forKey: "favorites.backup") == garbage, "unreadable data is backed up")

// Nothing saved: nil, no backup.
check(SavedList.load(Entry.self, key: "tagList", defaults: defaults) == nil, "missing key loads as nil")
check(defaults.data(forKey: "tagList.backup") == nil, "missing key makes no backup")

// An empty saved list is a real choice (all servers removed) and loads as empty, not nil.
defaults.set(Data("[]".utf8), forKey: "empty")
check(SavedList.load(Entry.self, key: "empty", defaults: defaults) == [], "empty list loads as empty")

// MARK: Writing from more than one instance

struct Item: Codable, Equatable, Identifiable {
    var id: String
    var name: String
}
func stored(_ key: String) -> [Item]? { defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([Item].self, from: $0) } }
func names(_ key: String) -> [String] { (stored(key) ?? []).map(\.name) }

// Two instances start from the same list and each makes a change: both changes survive.
let a1 = Item(id: "1", name: "NAS"), b1 = Item(id: "2", name: "Pi")
defaults.set(try JSONEncoder().encode([a1, b1]), forKey: "two")
let first = SavedList.Writer<Item>(key: "two", base: [a1, b1], defaults: defaults)
let second = SavedList.Writer<Item>(key: "two", base: [a1, b1], defaults: defaults)
first.save([a1, b1, Item(id: "3", name: "Cloud")])
second.save([a1, Item(id: "2", name: "Pi 2")])
check(names("two") == ["NAS", "Pi 2", "Cloud"], "second instance renames one and deletes none of the first's additions")
second.save([Item(id: "2", name: "Pi 2")])
check(names("two") == ["Pi 2", "Cloud"], "second instance deletes only its own entry")
first.save([a1, b1, Item(id: "3", name: "Cloud"), Item(id: "4", name: "Box")])
check(names("two") == ["Pi 2", "Cloud", "Box"], "first instance adds without bringing back what the second deleted")

// An instance that started with an empty list does not wipe the stored one.
defaults.set(try JSONEncoder().encode([a1, b1]), forKey: "stale")
let stale = SavedList.Writer<Item>(key: "stale", base: [], defaults: defaults)
stale.save([Item(id: "9", name: "New")])
check(names("stale") == ["NAS", "Pi", "New"], "instance with an empty list only adds its entry")

// Unreadable data: nothing is written, the data is backed up, and a change after it does not replace it.
defaults.set(garbage, forKey: "bad")
var asked = 0
let blocked = SavedList.Writer<Item>(key: "bad", base: [], defaults: defaults) { asked += 1; return false }
check(blocked.blocked, "unreadable data blocks saving")
blocked.save([Item(id: "1", name: "X")])
blocked.save([Item(id: "1", name: "X"), Item(id: "2", name: "Y")])
check(defaults.data(forKey: "bad") == garbage, "a change after unreadable data leaves the data alone")
check(defaults.data(forKey: "bad.backup") == garbage, "unreadable data is backed up on the blocked save")
check(asked == 1, "the person is asked once")

// Saying yes starts a new list over the unreadable one (the backup stays).
defaults.set(garbage, forKey: "bad2")
let agreed = SavedList.Writer<Item>(key: "bad2", base: [], defaults: defaults) { true }
agreed.save([Item(id: "1", name: "X")])
check(names("bad2") == ["X"], "agreeing writes a new list")
check(defaults.data(forKey: "bad2.backup") == garbage, "the old data stays in the backup")

// An instance that is blocked on its own empty start does not write [] over data that became readable.
defaults.removeObject(forKey: "late")
let late = SavedList.Writer<Item>(key: "late", base: [], defaults: defaults)
defaults.set(try JSONEncoder().encode([a1]), forKey: "late")
late.save([])
check(names("late") == ["NAS"], "saving an unchanged empty list keeps another instance's entries")

// Moving entries keeps the instance's order.
defaults.set(try JSONEncoder().encode([a1, b1]), forKey: "move")
let mover = SavedList.Writer<Item>(key: "move", base: [a1, b1], defaults: defaults)
mover.save([b1, a1])
check(names("move") == ["Pi", "NAS"], "reordering is saved")

cleanUp()
print(failures == 0 ? "all passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
