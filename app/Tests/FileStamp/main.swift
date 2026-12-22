import Foundation

// BAM-153: the image viewer checks that the file at a name is still the one on screen.
nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok   \(what)" : "FAIL \(what)"); if !ok { failures += 1 } }

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

// TMPDIR first: inside the waker's sandbox only that one is writable.
let tmp = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory
let root = tmp.appendingPathComponent("bamboo-filestamp-\(getpid())")
do { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) } catch { fail("cannot make \(root.path): \(error)") }

func write(_ name: String, _ text: String) -> URL {
    let url = root.appendingPathComponent(name)
    do { try Data(text.utf8).write(to: url) } catch { fail("cannot write \(url.path): \(error)") }
    return url
}
func stamp(_ url: URL) -> FileStamp {
    guard case .success(let s) = FileStamp.look(url) else { fail("no stamp for \(url.path)") }
    return s
}

let a = write("a.jpg", "AAAA")
let b = write("b.jpg", "BBBBBB")
let shown = stamp(b)   // what the viewer saw: b.jpg

check(FileStamp.judge(b, against: shown) == .same, "an untouched file is the same")

// The bug of BAM-153: the window of the files deletes b.jpg and renames a.jpg to b.jpg.
do {
    try FileManager.default.removeItem(at: b)
    try FileManager.default.moveItem(at: a, to: b)
} catch { fail("\(error)") }
check(FileStamp.judge(b, against: shown) == .differs, "b.jpg deleted and another file renamed to b.jpg is not the picture on screen")

let c = write("c.jpg", "CCCC")
let seen = stamp(c)
check(FileStamp.judge(root.appendingPathComponent("none.jpg"), against: seen) == .differs, "a missing file is not the picture on screen")

// Same size, replaced: the file number (local disk) or the creation time tells.
do {
    try FileManager.default.removeItem(at: c)
    _ = write("c.jpg", "DDDD")
}
check(FileStamp.judge(c, against: seen) == .differs, "a file of the same size written anew is not the same")

// Renaming the file itself keeps it the same file.
let d = write("d.jpg", "EEEEE")
let dStamp = stamp(d)
let e = root.appendingPathComponent("e.jpg")
do { try FileManager.default.moveItem(at: d, to: e) } catch { fail("\(error)") }
check(FileStamp.judge(e, against: dStamp) == .same, "a file renamed in place is the same file")

// Rewritten in place with other content of another size.
let f = write("f.jpg", "FF")
let fStamp = stamp(f)
do { try Data("FFFFFFFF".utf8).write(to: f) } catch { fail("\(error)") }
check(FileStamp.judge(f, against: fStamp) == .differs, "a file rewritten in place is not the one that was shown")

// Not a plain file: nothing can be said.
check(FileStamp.judge(root, against: fStamp) == .unknown, "a folder cannot be told")

// Async: no stamp means unknown; a real one is answered.
Task {
    let none = await FileStamp.verdict(of: e, against: nil)
    let same = await FileStamp.verdict(of: e, against: dStamp)
    let gone = await FileStamp.verdict(of: root.appendingPathComponent("none.jpg"), against: dStamp)
    let taken = await FileStamp.take(e)
    let missing = await FileStamp.take(root.appendingPathComponent("none.jpg"))
    let there = await FileStamp.exists(e)
    let notThere = await FileStamp.exists(root.appendingPathComponent("none.jpg"))
    let results = ["\(none)", "\(same)", "\(gone)", "\(taken == dStamp)", "\(missing == nil)", "\(there)", "\(notThere)"]
    check(results == ["unknown", "same", "differs", "true", "true", "true", "false"], "async answers: \(results)")
    try? FileManager.default.removeItem(at: root)
    print(failures == 0 ? "all passed" : "\(failures) failed")
    exit(failures == 0 ? 0 : 1)
}
dispatchMain()
