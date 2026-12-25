import Foundation

// Run with scripts/test.sh. Compiled together with app/Sources/SafeReplace.swift only.

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

struct Boom: Error {}

/// A server that is a dictionary of path to content.
final class FakeStore: ReplaceStore {
    var files: [String: String]
    var failRename = false
    init(_ files: [String: String]) { self.files = files }
    /// The removal is refused after so many items.
    var refuseAfter: Int?
    func removeRecursively(_ path: String) throws {
        for key in files.keys.sorted() where key == path || key.hasPrefix(path + "/") {
            if let n = refuseAfter { if n == 0 { throw Boom() }; refuseAfter = n - 1 }
            files[key] = nil
        }
    }
    func rename(_ from: String, to: String) throws {
        if failRename { throw Boom() }
        guard let content = files.removeValue(forKey: from) else { throw Boom() }
        files[to] = content
    }
}

// The transfer works: the new content takes the name, nothing is left under the temporary one.
do {
    let store = FakeStore(["/b/a.txt": "old"])
    try SafeReplace.replace("/b/a.txt", using: "/b/.tmp", on: store) { store.files["/b/.tmp"] = "new" }
    check(store.files == ["/b/a.txt": "new"], "successful replace leaves only the new file")
}

// The transfer fails half way: the old file stays and the partial one is removed.
do {
    let store = FakeStore(["/b/a.txt": "old"])
    var failed = false
    do {
        try SafeReplace.replace("/b/a.txt", using: "/b/.tmp", on: store) {
            store.files["/b/.tmp"] = "ne"
            throw Boom()
        }
    } catch { failed = true }
    check(failed, "a failed transfer is reported")
    check(store.files == ["/b/a.txt": "old"], "a failed transfer keeps the old file and leaves no partial one")
}

// The transfer completes but the rename fails: the new copy is kept, and the error says where.
do {
    let store = FakeStore(["/b/a.txt": "old"])
    var stranded: SafeReplace.Stranded?
    do {
        try SafeReplace.replace("/b/a.txt", using: "/b/.tmp", on: store) {
            store.files["/b/.tmp"] = "new"
            store.failRename = true
        }
    } catch { stranded = error as? SafeReplace.Stranded }
    check(stranded?.path == "/b/.tmp", "a failed rename reports where the new copy is")
    check(store.files["/b/.tmp"] == "new", "a failed rename keeps the new copy")
}

// A file that must stay the same item is written into: the temporary copy goes when that worked.
do {
    let store = FakeStore(["/b/a.txt": "old", "/b/.tmp": "new"])
    try SafeReplace.writeInto(using: "/b/.tmp", on: store) { store.files["/b/a.txt"] = "new" }
    check(store.files == ["/b/a.txt": "new"], "written into: only the file is left")
}

// Written into, and it failed half way: the whole new version is still there, and the error says where.
do {
    let store = FakeStore(["/b/a.txt": "old", "/b/.tmp": "new"])
    var half: SafeReplace.HalfWritten?
    do {
        try SafeReplace.writeInto(using: "/b/.tmp", on: store) {
            store.files["/b/a.txt"] = "n"
            throw Boom()
        }
    } catch { half = error as? SafeReplace.HalfWritten }
    check(half?.path == "/b/.tmp" && store.files["/b/.tmp"] == "new", "a half written file: the new version stays beside it")
}

// The file could not even be opened: nothing happened to it, so nothing is said about half of a file.
do {
    let store = FakeStore(["/b/a.txt": "old", "/b/.tmp": "new"])
    var plain = false
    do {
        try SafeReplace.writeInto(using: "/b/.tmp", unchanged: { store.files["/b/a.txt"] == "old" }, on: store) { throw Boom() }
    } catch { plain = error is Boom }
    check(plain && store.files["/b/a.txt"] == "old", "a file that cannot be opened: the plain error")
}

// The folder takes no temporary file: the message then points to this Mac.
do {
    let store = FakeStore(["/b/a.txt": "old"])
    var half: SafeReplace.HalfWritten?
    do { try SafeReplace.writeInto(using: nil, on: store) { store.files["/b/a.txt"] = "n"; throw Boom() } } catch { half = error as? SafeReplace.HalfWritten }
    check(half != nil && half?.path == nil, "written straight into the file: no path is named")
}

// The old folder was removed only in part: the whole new one stays, and the error says where.
do {
    let store = FakeStore(["/b/d/1": "old", "/b/d/2": "old", "/b/.tmp": "new"])
    store.refuseAfter = 1
    var stranded: SafeReplace.Stranded?
    do { try SafeReplace.swapIn("/b/.tmp", for: "/b/d", on: store) } catch { stranded = error as? SafeReplace.Stranded }
    check(stranded?.path == "/b/.tmp" && store.files["/b/.tmp"] == "new" && store.files["/b/d/1"] == nil, "a half removed folder: the new version stays")
}

// The old file could not be removed at all: an ordinary error, so the caller takes the new copy away.
do {
    let store = FakeStore(["/b/a.txt": "old", "/b/.tmp": "new"])
    store.refuseAfter = 0
    var plain = false
    do { try SafeReplace.swapIn("/b/.tmp", for: "/b/a.txt", on: store) { store.files["/b/a.txt"] == "old" } } catch { plain = error is Boom }
    check(plain && store.files["/b/a.txt"] == "old", "a file that cannot be removed: the plain error")
}

exit(failures == 0 ? 0 : 1)
