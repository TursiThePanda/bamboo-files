import Foundation

// Run with scripts/test.sh. The moves of the viewer and of Undo to another disk (#119, #123). The way over two
// disks is taken with `acrossDisks`, so no disk is mounted for it.

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}
nonisolated(unsafe) let fm = FileManager.default   // the tests run on one thread
let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory())
    .appendingPathComponent("bamboo-wholemove-\(UUID().uuidString)")
let notes = root.appendingPathComponent("notes"), there = root.appendingPathComponent("there")
try fm.createDirectory(at: there, withIntermediateDirectories: true)
atexit { try? fm.removeItem(at: root) }

func names(_ folder: URL) -> [String] { ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }
func text(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
func make(_ name: String, _ content: String = "x") throws -> URL {
    let url = root.appendingPathComponent(name)
    try Data(content.utf8).write(to: url)
    return url
}

let old = Date(timeIntervalSince1970: 1_600_000_000)
do {
    let src = try make("a.txt", "A")
    try fm.setAttributes([.modificationDate: old, .creationDate: old], ofItemAtPath: src.path)
    let dst = there.appendingPathComponent("a.txt")
    try WholeMove.move(src, to: dst, toPhone: false, acrossDisks: true, notes: notes)
    let attributes = try fm.attributesOfItem(atPath: dst.path)
    check(text(dst) == "A" && !fm.fileExists(atPath: src.path), "a file moves")
    check(attributes[.modificationDate] as? Date == old && attributes[.creationDate] as? Date == old, "with its dates")
    check(names(there) == ["a.txt"] && names(notes).isEmpty, "and leaves no part and no note")
}

// Something has the name: both stay as they are.
do {
    let src = try make("b.txt", "mine"), dst = there.appendingPathComponent("b.txt")
    try Data("theirs".utf8).write(to: dst)
    var failed = false
    do { try WholeMove.move(src, to: dst, toPhone: false, acrossDisks: true, notes: notes) } catch { failed = !(error is WholeMove.OriginalStays) }
    check(failed && text(src) == "mine" && text(dst) == "theirs", "an item that has the name is not replaced")
    check(names(there) == ["a.txt", "b.txt"] && names(notes).isEmpty, "the part is gone")
}

// While a large copy runs, the final name must not be there: polled from a second thread.
do {
    let src = root.appendingPathComponent("big")
    try fm.createDirectory(at: src, withIntermediateDirectories: true)
    for i in 0..<400 { try Data(repeating: 7, count: 20_000).write(to: src.appendingPathComponent("\(i)")) }
    let dst = there.appendingPathComponent("big")
    let lock = NSLock()
    nonisolated(unsafe) var over = false, early = false   // behind the lock
    let started = DispatchSemaphore(value: 0)
    let watcher = Thread {
        started.signal()
        while true {
            let list = (try? FileManager.default.contentsOfDirectory(atPath: there.path)) ?? []
            let inside = list.contains("big") ? ((try? FileManager.default.contentsOfDirectory(atPath: dst.path))?.count ?? 400) : 400
            lock.lock()
            if over { lock.unlock(); return }
            if inside < 400 { early = true }
            lock.unlock()
        }
    }
    watcher.start()
    started.wait()
    try WholeMove.move(src, to: dst, toPhone: false, acrossDisks: true, notes: notes)
    lock.lock(); over = true; let tooEarly = early; lock.unlock()
    check(!tooEarly, "the final name never shows a part of the folder")
    check(names(dst).count == 400 && !fm.fileExists(atPath: src.path), "the folder arrived whole")
}

// The original cannot be removed: the copy counts, and it is said.
do {
    let src = try make("locked.txt", "L"), dst = there.appendingPathComponent("locked.txt")
    let folder = root.appendingPathComponent("closed")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let inside = folder.appendingPathComponent("locked.txt")
    try fm.moveItem(at: src, to: inside)
    try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
    var stays = false
    do { try WholeMove.move(inside, to: dst, toPhone: false, acrossDisks: true, notes: notes) } catch { stays = error is WholeMove.OriginalStays }
    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
    check(stays && text(dst) == "L" && text(inside) == "L", "an original that cannot go is reported as such")
}

// A source that cannot be read leaves nothing at the destination.
do {
    let src = root.appendingPathComponent("half")
    try fm.createDirectory(at: src, withIntermediateDirectories: true)
    try Data("1".utf8).write(to: src.appendingPathComponent("1"))
    try Data("2".utf8).write(to: src.appendingPathComponent("2"))
    try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: src.appendingPathComponent("2").path)
    var failed = false
    do { try WholeMove.move(src, to: there.appendingPathComponent("half"), toPhone: false, acrossDisks: true, notes: notes) } catch { failed = !(error is WholeMove.OriginalStays) }
    check(failed && names(src) == ["1", "2"], "a copy that fails takes nothing from the source")
    check(!names(there).contains { $0 == "half" || $0.hasPrefix(UnfinishedCopies.prefix) }, "and leaves nothing behind")
}

// A folder with what makes a copy difficult: a tag, a link, a hidden file, a locked and a read-only folder.
do {
    let src = root.appendingPathComponent("odd"), dst = there.appendingPathComponent("odd")
    for f in ["locked", "readonly"] { try fm.createDirectory(at: src.appendingPathComponent(f), withIntermediateDirectories: true); try Data(f.utf8).write(to: src.appendingPathComponent(f + "/in.txt")) }
    try Data("h".utf8).write(to: src.appendingPathComponent(".hidden"))
    try fm.createSymbolicLink(atPath: src.appendingPathComponent("link").path, withDestinationPath: "nowhere")
    try (src.appendingPathComponent(".hidden") as NSURL).setResourceValue(["Red"], forKey: .tagNamesKey)
    try fm.setAttributes([.modificationDate: old], ofItemAtPath: src.appendingPathComponent(".hidden").path)
    chmod(src.appendingPathComponent("readonly").path, 0o555)
    chflags(src.appendingPathComponent("locked").path, UInt32(UF_IMMUTABLE))
    defer { for u in [src, dst] { chflags(u.appendingPathComponent("locked").path, 0); chmod(u.appendingPathComponent("readonly").path, 0o755) } }
    try WholeMove.copy(src, to: dst, notes: notes)
    var info = stat(), mode = stat()
    lstat(dst.appendingPathComponent("locked").path, &info); lstat(dst.appendingPathComponent("readonly").path, &mode)
    check(names(dst) == names(src) && text(dst.appendingPathComponent("locked/in.txt")) == "locked" && text(dst.appendingPathComponent("readonly/in.txt")) == "readonly",
          "a folder with a locked and a read-only folder in it arrives whole")
    check(info.st_flags & UInt32(UF_IMMUTABLE) != 0 && mode.st_mode & 0o777 == 0o555, "they are locked and read-only again")
    check((try? fm.destinationOfSymbolicLink(atPath: dst.appendingPathComponent("link").path)) == "nowhere", "a link stays a link")
    let hidden = dst.appendingPathComponent(".hidden")
    check((try? hidden.resourceValues(forKeys: [.tagNamesKey]))?.tagNames == ["Red"] && (try? fm.attributesOfItem(atPath: hidden.path)[.modificationDate] as? Date) == old, "tags and dates come along")
}

// A share may refuse an attribute (an SMB share does, com.apple.provenance on a hidden name): only that is passed over.
do {
    let watch = CopyWatch()
    check(watch.failed(what: COPYFILE_COPY_XATTR, code: EACCES, source: nil) == COPYFILE_CONTINUE && watch.failure == nil, "an attribute that is refused does not end the copy")
    check(watch.failed(what: COPYFILE_RECURSE_FILE, code: EACCES, source: nil) == COPYFILE_QUIT && watch.failure?.code == EACCES, "a file that is refused does")
    check(watch.failed(what: COPYFILE_COPY_DATA, code: ENOSPC, source: nil) == COPYFILE_QUIT && watch.failure?.code == EACCES, "and the first reason is the one that is told")
}

// One disk: a plain rename, the item keeps its number.
do {
    let src = try make("same.txt"), dst = there.appendingPathComponent("same.txt")
    var before = stat(), after = stat()
    stat(src.path, &before)
    try WholeMove.move(src, to: dst, toPhone: false, notes: notes)
    stat(dst.path, &after)
    check(before.st_ino == after.st_ino, "on one disk it is a rename")
}

exit(failures == 0 ? 0 : 1)
