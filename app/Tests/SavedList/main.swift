import Foundation

// Run with scripts/test.sh. Compiled together with app/Sources/SavedList.swift only.

enum Kind: String, Codable { case smb, sftp }
struct Entry: Codable, Equatable {
    var name: String
    var kind: Kind
}

var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

let suite = "cz.red-panda.bamboo.tests.\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: suite)!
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

cleanUp()
print(failures == 0 ? "all passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
