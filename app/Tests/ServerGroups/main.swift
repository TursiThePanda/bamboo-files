import Foundation

// Run with scripts/test.sh. Compiled together with app/Sources/SavedList.swift and ServerGroups.swift.

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

// One name for every run: macOS writes the file again after the test has removed it (#83).
let suite = "cz.red-panda.bamboo.tests.ServerGroups"
UserDefaults.standard.removePersistentDomain(forName: suite)
nonisolated(unsafe) let defaults = UserDefaults(suiteName: suite)!   // the tests run on one thread
func cleanUp() {
    defaults.removePersistentDomain(forName: suite)
    let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Preferences/\(suite).plist")
    try? FileManager.default.removeItem(at: file)
}

/// The same shape as Server's new fields: optional, so synthesized decoding ignores their absence.
struct Stored: Identifiable, Codable, Equatable, ServerGrouped {
    var id = UUID()
    var name: String
    var autoMount = true
    var icon: String?
    var iconColor: Int?
    var groupID: UUID?
}

// Servers saved before icon, colour and group existed decode unchanged.
let old = Data(#"[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","name":"NAS","autoMount":false}]"#.utf8)
let oldLoaded = SavedList.decode(Stored.self, from: old)
check(oldLoaded.items.count == 1 && oldLoaded.skipped == 0 && !oldLoaded.unreadable, "old server decodes")
check(oldLoaded.items.first?.icon == nil && oldLoaded.items.first?.iconColor == nil && oldLoaded.items.first?.groupID == nil, "new fields are nil on an old server")
check(oldLoaded.items.first?.autoMount == false && oldLoaded.items.first?.name == "NAS", "old fields keep their values")

// New fields survive a round trip.
let gid = UUID()
let fresh = Stored(name: "Pi", icon: "externaldrive", iconColor: 3, groupID: gid)
let back = try JSONDecoder().decode([Stored].self, from: JSONEncoder().encode([fresh]))
check(back == [fresh], "icon, colour and group round-trip")

check(ServerAppearance.validColor(nil) == nil, "no colour stays default")
check(ServerAppearance.validColor(3) == 3, "palette colour is kept")
check(ServerAppearance.validSymbol("server.rack") == "server.rack", "known symbol is kept")
check(ServerAppearance.validSymbol(nil) == nil && ServerAppearance.validSymbol("") == nil, "no or empty symbol means the protocol's")
check(ServerAppearance.validSymbol("no.such.symbol.name") == nil, "unknown symbol means the protocol's")
check(ServerAppearance.validColor(99) == nil && ServerAppearance.validColor(-1) == nil, "colour outside the palette means default")

// Deleting a group ungroups its servers and nothing else.
let other = UUID()
var servers = [Stored(name: "A", groupID: gid), Stored(name: "B", groupID: other), Stored(name: "C"), Stored(name: "D", icon: "cloud", iconColor: 2, groupID: gid)]
let namesBefore = servers.map(\.name)
ServerAppearance.ungroup(&servers, group: gid)
check(servers.map(\.groupID) == [nil, other, nil, nil], "only the deleted group's servers are ungrouped")
check(servers.map(\.name) == namesBefore, "server order is unchanged")
check(servers[3].icon == "cloud" && servers[3].iconColor == 2, "icon and colour stay when ungrouped")

// Reordering inside a group leaves the other servers where they are.
var mixed = [Stored(name: "A", groupID: gid), Stored(name: "B"), Stored(name: "C", groupID: gid), Stored(name: "D"), Stored(name: "E", groupID: gid)]
ServerAppearance.moveWithin(&mixed, group: gid, from: IndexSet(integer: 2), to: 0)
check(mixed.map(\.name) == ["E", "B", "A", "D", "C"], "move inside a group refills the group's slots")
ServerAppearance.moveWithin(&mixed, group: nil, from: IndexSet(integer: 0), to: 2)
check(mixed.map(\.name) == ["E", "D", "A", "B", "C"], "move among the ungrouped servers")

// Assigning puts the server after the group's last one.
var assigned = [Stored(name: "A", groupID: gid), Stored(name: "B"), Stored(name: "C", groupID: gid), Stored(name: "D")]
ServerAppearance.assign(&assigned, assigned[1].id, to: gid)
check(assigned.map(\.name) == ["A", "C", "B", "D"] && assigned[2].groupID == gid, "assigned server joins the end of the group")
ServerAppearance.assign(&assigned, assigned[0].id, to: nil)
check(assigned.map(\.name) == ["C", "B", "D", "A"] && assigned[3].groupID == nil, "ungrouped server goes after the other ungrouped ones")
let orderBefore = assigned.map(\.name)
ServerAppearance.assign(&assigned, assigned[3].id, to: nil)
check(assigned.map(\.name) == orderBefore, "assigning to the current group changes nothing")

MainActor.assumeIsolated {
    // Store: add, rename, collapse, reorder, remove; persisted.
    let store = ServerGroupStore(defaults: defaults)
    check(store.groups.isEmpty, "no groups at first")
    let a = store.add(name: "Home"), b = store.add(name: "Work"), c = store.add(name: "Lab")
    store.rename(b.id, to: "Office")
    store.setCollapsed(c.id, true)
    store.move(from: IndexSet(integer: 2), to: 0)
    check(store.groups.map(\.name) == ["Lab", "Home", "Office"], "groups reorder")
    store.move(from: IndexSet(integer: 0), to: 3)
    check(store.groups.map(\.name) == ["Home", "Office", "Lab"], "group moves to the end")

    let reloaded = ServerGroupStore(defaults: defaults)
    check(reloaded.groups.map(\.name) == ["Home", "Office", "Lab"], "order is saved")
    check(reloaded.groups.last?.collapsed == true && reloaded.groups.first?.collapsed == false, "collapsed state is saved")
    check(reloaded.group(a.id)?.name == "Home" && reloaded.group(nil) == nil, "group lookup")

    store.remove(a.id)
    check(ServerGroupStore(defaults: defaults).groups.map(\.name) == ["Office", "Lab"], "removed group stays removed")
}

do {
    var list = ["a", "b", "c", "d"]
    ServerAppearance.move(&list, from: IndexSet(integer: 0), to: 3)
    check(list == ["b", "c", "a", "d"], "move down puts the item before the destination")
    ServerAppearance.move(&list, from: IndexSet(integer: 3), to: 0)
    check(list == ["d", "b", "c", "a"], "move up")
    ServerAppearance.move(&list, from: IndexSet([0, 1]), to: 4)
    check(list == ["c", "a", "d", "b"], "several items move together to the end")
}

cleanUp()
if failures > 0 { print("\(failures) failed"); exit(1) }
print("all passed")
