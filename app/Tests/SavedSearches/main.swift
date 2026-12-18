import Foundation

// Run with scripts/test.sh. Compiled together with app/Sources/SavedList.swift and SavedSearches.swift.

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

let suite = "cz.red-panda.bamboo.tests.\(UUID().uuidString)"
nonisolated(unsafe) let defaults = UserDefaults(suiteName: suite)!   // the tests run on one thread
func cleanUp() {
    defaults.removePersistentDomain(forName: suite)
    let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Preferences/\(suite).plist")
    try? FileManager.default.removeItem(at: file)
}

let store = SavedSearchStore(defaults: defaults)
check(store.items.isEmpty, "nothing saved at first")
check(store.add(name: nil, text: "  ", folder: "/tmp") == nil, "empty text is not saved")

let a = store.add(name: nil, text: "invoice", folder: "/Users/x/Documents")!
check(a.name == "invoice – Documents", "default name is text and folder")
let b = store.add(name: " Taxes ", text: "tax", folder: "/Users/x")!
check(b.name == "Taxes", "given name is trimmed")
check(store.add(name: "again", text: "invoice", folder: "/Users/x/Documents")?.id == a.id, "same search is kept once")
check(store.items.count == 2, "two searches saved")

// A second store reading the same defaults sees the list: it survives a restart.
let reloaded = SavedSearchStore(defaults: defaults)
check(reloaded.items == store.items, "saved list loads again unchanged")

store.rename(a.id, to: "Bills")
store.rename(b.id, to: "   ")
check(store.items.map(\.name) == ["Bills", "Taxes"], "rename works, blank name is ignored")

let c = store.add(name: "Photos", text: "jpg", folder: "/Volumes/Gone")!
store.move(from: IndexSet(integer: 2), to: 0)
check(store.items.map(\.id) == [c.id, a.id, b.id], "move to the top")
store.move(from: IndexSet(integer: 0), to: 3)
check(store.items.map(\.id) == [a.id, b.id, c.id], "move to the end")
check(SavedSearchStore(defaults: defaults).items.map(\.id) == [a.id, b.id, c.id], "order is saved")

store.remove(b.id)
check(SavedSearchStore(defaults: defaults).items.map(\.id) == [a.id, c.id], "remove is saved")

// A damaged entry does not take the others with it.
var raw = try JSONSerialization.jsonObject(with: defaults.data(forKey: SavedSearchStore.key)!) as! [[String: Any]]
raw.insert(["name": 5], at: 1)
defaults.set(try JSONSerialization.data(withJSONObject: raw), forKey: SavedSearchStore.key)
check(SavedSearchStore(defaults: defaults).items.map(\.id) == [a.id, c.id], "bad entry is skipped")

// Searches on servers: the address is kept, and the same text and path on two servers are two searches.
let s1 = store.add(name: nil, text: "report", folder: "/home/x", address: "sftp://u@one.example/home/x")!
let s2 = store.add(name: nil, text: "report", folder: "/home/x", address: "sftp://u@two.example/home/x")!
check(s1.id != s2.id && store.items.count == 4, "same text and path on two servers are two searches")
check(store.add(name: "again", text: "report", folder: "/home/x", address: "sftp://u@one.example/home/x")?.id == s1.id, "same search on the same server is kept once")
check(store.add(name: nil, text: "report", folder: "/home/x")?.address == nil, "a local search with the same path is another one")
check(s1.isServer && s1.serverURL?.host == "one.example" && !a.isServer && a.serverURL == nil, "server searches say so")
check(SavedSearch.defaultName(text: "report", folder: "/home/x", host: "one.example") == "report – x · one.example" && SavedSearch.defaultName(text: "t", folder: "/", host: "h") == "t – h", "default name of a server search")
let reloaded2 = SavedSearchStore(defaults: defaults)
check(reloaded2.items == store.items && reloaded2.items.contains { $0.address == "sftp://u@two.example/home/x" }, "the address is saved and loads again")
let stored = String(decoding: defaults.data(forKey: SavedSearchStore.key)!, as: UTF8.self)
check(!stored.contains("secret") && !stored.lowercased().contains("password"), "nothing secret is stored")

// The old format (before servers): no address, still loads, and is local.
let oldID = UUID()
let oldJSON = "[{\"id\":\"\(oldID.uuidString)\",\"name\":\"Old\",\"text\":\"tax\",\"folder\":\"/Users/x\"}]"
defaults.set(Data(oldJSON.utf8), forKey: SavedSearchStore.key)
let old = SavedSearchStore(defaults: defaults)
check(old.items.count == 1 && old.items[0].id == oldID && old.items[0].name == "Old" && old.items[0].address == nil && !old.items[0].isServer, "old saved search loads unchanged, as a local one")
old.add(name: nil, text: "x", folder: "/y", address: "ftp://h/y")
check(SavedSearchStore(defaults: defaults).items.map(\.name).first == "Old" && SavedSearchStore(defaults: defaults).items.count == 2, "old and new entries live in one list")

cleanUp()
if failures > 0 { print("\(failures) failed"); exit(1) }
print("all passed")
