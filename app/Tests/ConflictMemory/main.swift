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
    m.remember(.replace, merge: false, mixed: false, noTrash: false)
    check(m.answer(merge: false, mixed: false, noTrash: false) == .replace, "files: the answer is remembered")
    check(m.answer(merge: false, mixed: true, noTrash: false) == nil, "folder against file: asked, not Replace")
    check(m.answer(merge: true, mixed: false, noTrash: false) == nil, "merge of folders: not decided by the answer for files")
}

// Replace said about a folder against a file is not remembered for the files that follow.
do {
    var m = ConflictMemory()
    m.remember(.replace, merge: false, mixed: true, noTrash: false)
    check(m.answer(merge: false, mixed: false, noTrash: false) == nil, "mixed answer not remembered for files")
    check(m.answer(merge: false, mixed: true, noTrash: false) == nil, "mixed answer not remembered for mixed")
    check(m.answer(merge: true, mixed: false, noTrash: false) == nil, "mixed answer not remembered for folders")
}

// The answer for folders stays with folders.
do {
    var m = ConflictMemory()
    m.remember(.merge, merge: true, mixed: false, noTrash: false)
    check(m.answer(merge: true, mixed: false, noTrash: false) == .merge, "folders: the answer is remembered")
    check(m.answer(merge: false, mixed: false, noTrash: false) == nil, "folders' answer does not decide files")
    check(m.answer(merge: false, mixed: true, noTrash: false) == nil, "folders' answer does not decide a mixed pair")
}

// A package against a package is a file pair where there is a Trash; everything else with a folder is asked.
do {
    func mixed(_ a: Bool, _ b: Bool, packages: Bool, noTrash: Bool = false, merge: Bool = false) -> Bool {
        ConflictMemory.isMixed(merge: merge, incomingIsFolder: a, existingIsFolder: b, bothPackages: packages, noTrash: noTrash)
    }
    check(!mixed(true, true, packages: true), "local package against package: like files, Apply to all stays")
    check(mixed(true, true, packages: true, noTrash: true), "package against package on a server: asked every time")
    check(mixed(true, true, packages: false), "plain folder against folder that cannot merge: mixed")
    check(mixed(true, false, packages: false), "folder against file: mixed")
    check(!mixed(false, false, packages: false), "file against file: not mixed")
    check(!mixed(true, true, packages: false, merge: true), "mergeable folders: not mixed")
}

// A Replace said where there is a Trash does not delete for good elsewhere in the same job (#242).
do {
    for merge in [false, true] {
        let what = merge ? "folders" : "files"
        var m = ConflictMemory()
        m.remember(.replace, merge: merge, mixed: false, noTrash: false)
        check(m.answer(merge: merge, mixed: false, noTrash: true) == nil, "\(what): Replace said with a Trash is asked again where there is none")
        check(m.answer(merge: merge, mixed: false, noTrash: false) == .replace, "\(what): and still holds where there is one")
        m.remember(.replace, merge: merge, mixed: false, noTrash: true)
        check(m.answer(merge: merge, mixed: false, noTrash: true) == .replace, "\(what): said for good, it holds without a Trash")
        check(m.answer(merge: merge, mixed: false, noTrash: false) == .replace, "\(what): and with one")
    }
    for choice in [ConflictChoice.skip, .keepBoth, .merge] {
        var m = ConflictMemory()
        m.remember(choice, merge: false, mixed: false, noTrash: false)
        check(m.answer(merge: false, mixed: false, noTrash: true) == choice, "\(choice) deletes nothing: it holds everywhere")
    }
    check(!ConflictMemory.holds(.replace, noTrash: true, told: false) && ConflictMemory.holds(.replace, noTrash: true, told: true)
          && ConflictMemory.holds(.skip, noTrash: true, told: false), "the same for the \"For all\" rule")
}

if failures > 0 { print("\(failures) failed"); exit(1) }
print("all passed")
