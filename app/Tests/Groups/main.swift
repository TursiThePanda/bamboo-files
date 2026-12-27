import Foundation

// Group By (#231): the split into groups with a fixed "now", the rows of a table with headings, and the
// arrow keys in a grid with groups.

nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String) {
    if !ok { failures += 1; print("FAIL \(what)") }
}
func equal<T: Equatable>(_ a: T, _ b: T, _ what: String) {
    if a != b { failures += 1; print("FAIL \(what): \(a), expected \(b)") }
}

nonisolated(unsafe) var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Europe/Prague") ?? .gmt
calendar.locale = Locale(identifier: "en_US_POSIX")
func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min)) ?? .distantPast
}

struct Item { let name: String; var facts = GroupFacts() }
func names(_ items: [Item]) -> String { items.map(\.name).joined(separator: " ") }
func headings(_ groups: [ItemGroup]) -> String { groups.map { "\($0.title) \($0.count)" }.joined(separator: ", ") }

// Dates, with "now" in the middle of a summer day.
let now = day(2026, 7, 15, 10)
func dated(_ name: String, _ date: Date?) -> Item { Item(name: name, facts: GroupFacts(modified: date)) }
let byDate = [
    dated("old", day(2024, 3, 1)), dated("may", day(2026, 5, 2)), dated("midnight", day(2026, 7, 15, 0)),
    dated("none", nil), dated("yesterday", day(2026, 7, 14, 23, 59)), dated("week", day(2026, 7, 8, 0)),
    dated("beforeWeek", day(2026, 7, 7, 23, 59)), dated("month", day(2026, 6, 15, 0)), dated("beforeMonth", day(2026, 6, 14, 23, 59)),
    dated("future", day(2026, 7, 16, 0)), dated("lastYear", day(2025, 12, 31, 23, 59)), dated("january", day(2026, 1, 1, 0)), dated("may2", day(2026, 5, 30)),
]
let dates = Grouper(.modified, now: now, calendar: calendar).split(byDate, facts: \.facts)
equal(headings(dates.groups), "After Today 1, Today 1, Yesterday 1, Previous 7 Days 1, Previous 30 Days 2, June 1, May 2, January 1, 2025 1, 2024 1, No Date 1", "date headings")
equal(names(dates.items), "future midnight yesterday week beforeWeek month beforeMonth may may2 january lastYear old none", "date order, items inside a group as they came")

// Early January: the last 30 days reach into the year before, whose older days are a year, not a month.
let january = Grouper(.modified, now: day(2027, 1, 5), calendar: calendar)
    .split([dated("a", day(2026, 12, 20)), dated("b", day(2026, 11, 20)), dated("c", day(2027, 1, 4))], facts: \.facts)
equal(headings(january.groups), "Yesterday 1, Previous 30 Days 1, 2026 1", "January")
// The day the clocks change is 23 hours long; yesterday is still yesterday.
let clocks = Grouper(.modified, now: day(2026, 3, 30, 0, 30), calendar: calendar)
    .split([dated("a", day(2026, 3, 29, 0, 10)), dated("b", day(2026, 3, 28, 23, 50))], facts: \.facts)
equal(headings(clocks.groups), "Yesterday 1, Previous 7 Days 1", "clock change")

// Size.
func sized(_ name: String, _ size: Int64?, folder: Bool = false) -> Item { Item(name: name, facts: GroupFacts(isFolder: folder, size: size)) }
let sizes = Grouper(.size, now: now, calendar: calendar).split([
    sized("small", 999_999), sized("folder", nil, folder: true), sized("big", 1_000_000_000), sized("empty", 0),
    sized("million", 1_000_000), sized("app", nil), sized("hundred", 100_000_000), sized("one", 1)], facts: \.facts)
equal(headings(sizes.groups), "Folders 1, 1 GB and More 1, 100 MB to 1 GB 1, 1 MB to 100 MB 1, Less than 1 MB 2, Empty Files 1, Unknown Size 1", "size headings")
equal(names(sizes.items), "folder big hundred million small one empty app", "size order")

// Kind: folders first, then by name; an unknown kind last.
func kind(_ name: String, _ kind: String, folder: Bool = false) -> Item { Item(name: name, facts: GroupFacts(isFolder: folder, kind: kind)) }
let kinds = Grouper(.kind, now: now, calendar: calendar).split([
    kind("b", "PDF"), kind("x", ""), kind("f", "Folder", folder: true), kind("a", "Archive"), kind("c", "PDF")], facts: \.facts)
equal(headings(kinds.groups), "Folders 1, Archive 1, PDF 2, Other 1", "kinds")
equal(names(kinds.items), "f a b c x", "kind order")

// Tags: the sidebar's order, an item once, the unknown tag before "No Tags".
func tagged(_ name: String, _ tags: [String]) -> Item { Item(name: name, facts: GroupFacts(tags: tags)) }
let tags = Grouper(.tags, now: now, calendar: calendar, tagOrder: ["Red", "Blue"]).split([
    tagged("none", []), tagged("both", ["Blue", "Red"]), tagged("blue", ["Blue"]), tagged("mine", ["Zebra"])], facts: \.facts)
equal(headings(tags.groups), "Red 1, Blue 1, Zebra 1, No Tags 1", "tags")
equal(names(tags.items), "both blue mine none", "tag order")
check(Grouper(.kind, now: now, calendar: calendar).split([Item](), facts: \.facts).groups.isEmpty, "no groups in an empty folder")

// Rows of a table: against the plain way to count them.
for sizes in [[], [3], [1, 1, 1], [2, 5, 1, 4], Array(repeating: 7, count: 40)] {
    let groups = sizes.map { ItemGroup(title: "g", count: $0) }
    let count = sizes.reduce(0, +)
    let rows = GroupedRows(itemCount: count, groups: groups)
    var plain: [Int?] = []
    var item = 0
    for size in sizes { plain.append(nil); for _ in 0..<size { plain.append(item); item += 1 } }
    equal(rows.count, plain.count, "rows \(sizes.count)")
    for (row, expected) in plain.enumerated() {
        equal(rows.item(at: row), expected, "item at \(row)")
        check((rows.heading(at: row) != nil) == (expected == nil), "heading at \(row)")
        if let expected { equal(rows.row(of: expected), row, "row of \(expected)") }
    }
    check(rows.item(at: -1) == nil && rows.item(at: plain.count) == nil && rows.heading(at: -1) == nil, "outside the table")
}
let flat = GroupedRows(itemCount: 5)
check((0..<5).allSatisfy { flat.item(at: $0) == $0 && flat.row(of: $0) == $0 && flat.heading(at: $0) == nil } && flat.count == 5, "no groups")
// Headings of another list would put every file one row off.
check(GroupedRows(itemCount: 4, groups: [ItemGroup(title: "g", count: 3)]).count == 4, "groups that do not fit are ignored")

// Arrow keys: 4 in a line, groups of 6 and 3.
//  0 1 2 3
//  4 5
//  -
//  6 7 8
let two = [ItemGroup(title: "a", count: 6), ItemGroup(title: "b", count: 3)]
func step(_ from: Int, _ d: GridStep.Direction, _ groups: [ItemGroup] = two) -> Int { GridStep.next(from: from, d, perLine: 4, count: 9, groups: groups) }
equal([step(0, .lineDown), step(1, .lineDown), step(3, .lineDown)], [4, 5, 5], "down inside a group")
equal([step(4, .lineDown), step(5, .lineDown), step(7, .lineDown)], [6, 7, 7], "down into the next group")
equal([step(6, .lineUp), step(7, .lineUp), step(8, .lineUp), step(5, .lineUp), step(2, .lineUp)], [4, 5, 5, 1, 2], "up")
equal([step(5, .on), step(6, .back), step(8, .on), step(0, .back), step(-1, .on)], [6, 5, 8, 0, 0], "left and right")
equal([step(3, .lineDown, []), step(6, .lineDown, []), step(8, .lineUp, []), step(2, .lineUp, [])], [7, 8, 4, 0], "without groups")

// A big folder is split on the main thread, so it has to be quick.
let many = (0..<50_000).map { dated("f\($0)", now.addingTimeInterval(-Double($0 * 1300))) }
let start = Date()
_ = Grouper(.modified, now: now, calendar: calendar).split(many, facts: \.facts)
print("  50 000 items split in \(Int(Date().timeIntervalSince(start) * 1000)) ms (not optimised)")

print(failures == 0 ? "Groups: all passed" : "Groups: \(failures) failed")
exit(failures == 0 ? 0 : 1)
