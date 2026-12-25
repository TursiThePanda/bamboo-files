import Foundation

// Run with scripts/test.sh. Compiled together with app/Sources/EditRecords.swift and SavedList.swift only.

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

// One name for every run: macOS writes the file again after the test has removed it (#83).
let suite = "cz.red-panda.bamboo.tests.EditRecords"
UserDefaults.standard.removePersistentDomain(forName: suite)
guard let defaults = UserDefaults(suiteName: suite) else { print("FAIL no defaults"); exit(1) }

func record(_ name: String, unsent: Bool = false, opened: Date = Date()) -> EditRecord {
    EditRecord(local: "/cache/\(name)", remote: "sftp://host/\(name)", date: Date(timeIntervalSinceReferenceDate: 812_345_678.123456),
               size: 10, serverModified: nil, unsent: unsent, opened: opened)
}

let a = record("a.txt")
EditRecords.save([a], defaults)
let back = EditRecords.load(defaults)
check(back == [a], "a record comes back as it was saved")
check(EditRecords.state(a, now: (a.date, 10)) == .clean, "the copy as it was: nothing to send")
check(EditRecords.state(a, now: (a.date.addingTimeInterval(5), 10)) == .changed, "saved while Bamboo was not running (another date)")
check(EditRecords.state(a, now: (a.date, 11)) == .changed, "another size")
check(EditRecords.state(record("a.txt", unsent: true), now: (a.date, 10)) == .changed, "an upload that failed before the quit is not forgotten")
check(EditRecords.state(a, now: nil) == .gone, "no copy, nothing to remember")

// The limit drops the oldest, never one with changes.
let old = Date(timeIntervalSinceNow: -1_000_000)
EditRecords.save([record("mine.txt", unsent: true, opened: old), record("old.txt", opened: old)]
                 + (0..<EditRecords.most).map { record("f\($0)") }, defaults)
let names = Set(EditRecords.load(defaults).map(\.local))
check(names.contains("/cache/mine.txt") && !names.contains("/cache/old.txt") && names.count == EditRecords.most + 1, "the list is limited, changes are kept")

defaults.removePersistentDomain(forName: suite)
if failures > 0 { print("\(failures) FAILED"); exit(1) }
print("all EditRecords tests passed")
