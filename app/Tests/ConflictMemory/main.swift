import Foundation

// Run with scripts/test.sh. Compiled together with app/Sources/ConflictMemory.swift only.
// What "Apply to all" may remember in a copy or move (BAM-110, point 2).

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

// "Replace all" said about two files does not apply to a folder against a file, either way round.
do {
    var m = ConflictMemory()
    m.remember(.replace, merge: false, mixed: false)
    check(m.answer(merge: false, mixed: false) == .replace, "files: the answer is remembered")
    check(m.answer(merge: false, mixed: true) == nil, "folder against file: asked, not Replace")
    check(m.answer(merge: true, mixed: false) == nil, "merge of folders: not decided by the answer for files")
}

// Replace said about a folder against a file is not remembered for the files that follow.
do {
    var m = ConflictMemory()
    m.remember(.replace, merge: false, mixed: true)
    check(m.answer(merge: false, mixed: false) == nil, "mixed answer not remembered for files")
    check(m.answer(merge: false, mixed: true) == nil, "mixed answer not remembered for mixed")
    check(m.answer(merge: true, mixed: false) == nil, "mixed answer not remembered for folders")
}

// The answer for folders stays with folders.
do {
    var m = ConflictMemory()
    m.remember(.merge, merge: true, mixed: false)
    check(m.answer(merge: true, mixed: false) == .merge, "folders: the answer is remembered")
    check(m.answer(merge: false, mixed: false) == nil, "folders' answer does not decide files")
    check(m.answer(merge: false, mixed: true) == nil, "folders' answer does not decide a mixed pair")
}

if failures > 0 { print("\(failures) failed"); exit(1) }
print("all passed")
