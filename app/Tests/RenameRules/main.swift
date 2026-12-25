import Foundation

// Run with scripts/test.sh. Compiled together with app/Sources/SavedList.swift and RenameRules.swift.

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

// One name for every run: macOS writes the file again after the test has removed it (#83).
let suite = "cz.red-panda.bamboo.tests.RenameRules"
UserDefaults.standard.removePersistentDomain(forName: suite)
nonisolated(unsafe) let defaults = UserDefaults(suiteName: suite)!   // the tests run on one thread
func cleanUp() {
    defaults.removePersistentDomain(forName: suite)
    let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Preferences/\(suite).plist")
    try? FileManager.default.removeItem(at: file)
}

var lower = RenameStep(kind: .letterCase)
lower.letterCase = .lower
var number = RenameStep(kind: .number)
number.digits = 4
var date = RenameStep(kind: .date)
date.dateStyle = .compactTime
var find = RenameStep(kind: .replace)
find.find = "IMG_(\\d+)"
find.replacement = "Photo $1"
find.regex = true

let store = RenameRuleStore(defaults: defaults)
check(store.items.isEmpty, "nothing saved at first")
check(store.save(name: "  ", steps: [lower]) == nil, "blank name is not saved")
check(store.save(name: "Empty", steps: []) == nil, "no steps is not saved")

let a = store.save(name: " Small letters ", steps: [lower])!
check(a.name == "Small letters", "name is trimmed")
let b = store.save(name: "Photos: date + number", steps: [date, number, find])!
check(store.items.count == 2, "two rules saved")

let reloaded = RenameRuleStore(defaults: defaults)
check(reloaded.items == store.items, "rules load again unchanged")
check(reloaded.items[1].steps == [date, number, find], "every field of every step survives, in order")

check(store.rule(named: "SMALL LETTERS")?.id == a.id, "names are found without regard to case")
let again = store.save(name: "small letters", steps: [number])!
check(again.id == a.id && store.items.count == 2 && store.items[0].steps == [number], "same name replaces the steps")
check(store.items[0].name == "Small letters", "replacing keeps the first spelling")

check(!store.rename(a.id, to: "photos: DATE + number"), "rename to a name already taken is refused")
check(!store.rename(a.id, to: "   "), "rename to blank is refused")
check(store.rename(a.id, to: "Lower"), "rename works")
check(store.rename(a.id, to: "LOWER"), "a rule may change the case of its own name")
check(RenameRuleStore(defaults: defaults).items.map(\.name) == ["LOWER", "Photos: date + number"], "rename is saved")

store.remove(a.id)
check(RenameRuleStore(defaults: defaults).items.map(\.id) == [b.id], "remove is saved")

// A damaged entry does not take the others with it.
var raw = try JSONSerialization.jsonObject(with: defaults.data(forKey: RenameRuleStore.key)!) as! [[String: Any]]
raw.insert(["name": 5], at: 0)
defaults.set(try JSONSerialization.data(withJSONObject: raw), forKey: RenameRuleStore.key)
check(RenameRuleStore(defaults: defaults).items.map(\.id) == [b.id], "bad entry is skipped")

cleanUp()
if failures > 0 { print("\(failures) failed"); exit(1) }
print("all passed")
