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
check(FileStamp.judge(root.appendingPathComponent("none.jpg"), against: seen) == .gone, "a file that is not in its folder is gone")

// A link whose target is out of reach (ejected disk) is not "gone": the name is there.
let dangling = root.appendingPathComponent("dangling.jpg")
try? FileManager.default.createSymbolicLink(atPath: dangling.path, withDestinationPath: "/Volumes/NoSuchDisk-bamboo/x.jpg")
check(FileStamp.judge(dangling, against: seen) == .unknown, "a link to a vanished target is not declared gone")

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

// BAM-154, point 2: a file is "gone" only when its folder answers. A disk or share that went away
// leaves no folder, or an empty one in /Volumes: nothing is known then, and nothing leaves the strip.
check(FileStamp.failure(ENOENT, parent: .reachable) == .gone, "no such file in a folder that answers: gone")
check(FileStamp.failure(ENOENT, parent: .unusable) == .unknown, "no such file and no folder (ejected disk): unknown")
check(FileStamp.failure(ENOENT, parent: .hollowMount) == .unknown, "no such file in an empty mount point of a share that left: unknown")
check(FileStamp.failure(EIO, parent: .reachable) == .unknown, "an I/O error says nothing")
check(FileStamp.failure(ETIMEDOUT, parent: .reachable) == .unknown, "a share that times out says nothing")
check(FileStamp.failure(EACCES, parent: .reachable) == .unknown, "no permission says nothing")
check(FileStamp.failure(ENOTDIR, parent: .reachable) == .differs, "a folder component that is a file: another file")
check(FileStamp.isHollowMount(path: "/Volumes/NAS", device: 5, parentDevice: 5), "a directory in /Volumes on the disk of /Volumes is a leftover")
check(!FileStamp.isHollowMount(path: "/Volumes/NAS", device: 7, parentDevice: 5), "a mounted share is not")
check(!FileStamp.isHollowMount(path: "/Volumes/NAS/Pics", device: 5, parentDevice: 5), "a folder inside a share is not")
check(FileStamp.parent(of: root.appendingPathComponent("none.jpg")) == .reachable, "the temp folder answers")
check(FileStamp.parent(of: root.appendingPathComponent("no-folder/none.jpg")) == .unusable, "a missing folder is unusable")
check(FileStamp.judge(root.appendingPathComponent("no-folder/none.jpg"), against: seen) == .unknown, "a missing folder: the file is not declared gone")

// BAM-154, point 4: a delete for good asks the disk again after the answer.
let g = write("g.jpg", "GGG")
let gStamp = stamp(g)
check(FileStamp.mayDelete(g, stamp: gStamp), "the file the question was about may be deleted")
check(!FileStamp.mayDelete(g, stamp: nil), "no stamp: nothing is deleted")
do {
    try FileManager.default.removeItem(at: g)
    _ = write("g.jpg", "HHHH")
}
check(!FileStamp.mayDelete(g, stamp: gStamp), "a file another computer swapped during the question is kept")
do { try FileManager.default.removeItem(at: g) } catch { fail("\(error)") }
check(!FileStamp.mayDelete(g, stamp: gStamp), "a file that is gone is not deleted")

// BAM-154, point 1: only the busy picture waits.
do {
    var busy = BusyFiles()
    let one = URL(fileURLWithPath: "/pics/one.jpg"), two = URL(fileURLWithPath: "/pics/two.jpg")
    check(busy.begin(one), "a picture is taken for work")
    check(!busy.begin(one), "a second press on it is refused")
    check(busy.begin(two), "another picture is not held up")
    check(busy.contains(one) && busy.contains(two), "both are busy")
    busy.end(one)
    check(!busy.contains(one) && busy.begin(one), "when the work is done the picture is free again")
    busy.end(one); busy.end(one)
    check(!busy.contains(one) && busy.contains(two), "ending twice does no harm")
}

// BAM-155, point 1: the checked delete keeps what is not vouched for, and names it.
do {
    let k1 = write("k1.jpg", "1"), k2 = write("k2.jpg", "22"), k3 = root.appendingPathComponent("k3-missing.jpg")
    let k2Stamp = stamp(k2)
    let r = FileStamp.removeChecked([k1, k2, k3], stillSame: { FileStamp.mayDelete($0, stamp: $0.lastPathComponent == "k2.jpg" ? k2Stamp : nil) })
    check(r.deleted == [k2] && r.kept == ["k1.jpg", "k3-missing.jpg"] && r.failed.isEmpty, "only the vouched-for file goes (\(r.deleted), kept \(r.kept))")
    _ = write("k2.jpg", "3333")
    let r2 = FileStamp.removeChecked([k2], stillSame: { FileStamp.mayDelete($0, stamp: k2Stamp) })
    check(r2.deleted.isEmpty && r2.kept == ["k2.jpg"] && FileManager.default.fileExists(atPath: k2.path), "a swapped file is kept on disk")
    let k1Stamp = stamp(k1)
    let r3 = FileStamp.removeChecked([k1], stillSame: { FileStamp.mayDelete($0, stamp: k1Stamp) })
    check(r3.deleted == [k1] && r3.kept.isEmpty && !FileManager.default.fileExists(atPath: k1.path), "the same file is deleted")
    let r4 = FileStamp.removeChecked([k2], stillSame: nil)
    check(r4.deleted == [k2] && r4.kept.isEmpty, "no check asked: deleted")
}

// A delete that is watched: every file is counted and told, and it can be stopped on the way.
do {
    let fm = FileManager.default
    let outside = write("outside.txt", "stays")
    func folder() -> URL {
        let folder = root.appendingPathComponent("watched")
        do {
            try fm.createDirectory(at: folder.appendingPathComponent("in"), withIntermediateDirectories: true)
            for i in 0..<10 { try Data("x".utf8).write(to: folder.appendingPathComponent("in/f\(i)")) }
            try fm.createSymbolicLink(at: folder.appendingPathComponent("link"), withDestinationURL: outside)
        } catch { print("could not make the folder: \(error)"); exit(1) }
        return folder
    }
    let all = folder()
    // The folder, "in", ten files and the link.
    check(DeleteWatch.count([all], isOver: { false }) == 13, "all that is in a folder is counted, a link as one")
    check(DeleteWatch.count([all], isOver: { true }) == nil, "the counting ends with the delete")
    var told: [Int] = [], totals: [Int] = []
    // Waits at the first item until the counting beside it is through.
    let watch = DeleteWatch(countAfter: 0, isCancelled: { false }) { done, total, _ in
        if done == 1 { usleep(300_000) }
        told.append(done); totals.append(total)
    }
    let r = FileStamp.removeChecked([all], stillSame: nil, watch: watch)
    check(told == Array(1...13) && totals.dropFirst().allSatisfy { $0 == 13 }, "each item is told once, out of the right total (\(told), \(totals))")
    check(r.deleted == [all] && r.failed.isEmpty && !watch.stopped && !fm.fileExists(atPath: all.path), "the watched folder is gone")
    check(fm.fileExists(atPath: outside.path), "what a link points to stays")

    let half = folder(), next = write("next.txt", "stays")
    var seen = 0
    let stopping = DeleteWatch(isCancelled: { seen >= 5 }) { done, _, _ in seen = done }
    let s = FileStamp.removeChecked([half, next], stillSame: nil, watch: stopping)
    check(stopping.stopped && s.deleted.isEmpty && s.failed.isEmpty && s.kept.isEmpty, "a stopped delete is neither deleted nor failed")
    check(fm.fileExists(atPath: half.path) && fm.fileExists(atPath: next.path), "what was not reached stays")
    check((try? fm.contentsOfDirectory(atPath: half.path))?.isEmpty == false, "the folder keeps what is left in it")
    let early = DeleteWatch(isCancelled: { true }) { _, _, _ in }
    let e = FileStamp.removeChecked([next, half], stillSame: nil, watch: early)
    check(e.deleted.isEmpty && fm.fileExists(atPath: next.path), "cancelled before it began: nothing goes")
}

// Async: no stamp means unknown; a real one is answered.
Task {
    let none = await FileStamp.verdict(of: e, against: nil)
    let same = await FileStamp.verdict(of: e, against: dStamp)
    let gone = await FileStamp.verdict(of: root.appendingPathComponent("none.jpg"), against: dStamp)
    let taken = await FileStamp.take(e)
    let missing = await FileStamp.take(root.appendingPathComponent("none.jpg"))
    let there = await FileStamp.exists(e)
    let notThere = await FileStamp.exists(root.appendingPathComponent("none.jpg"))
    // BAM-155, point 2: only a file that is certainly gone leaves the strip.
    let vThere = await FileStamp.vanished(e)
    let vGone = await FileStamp.vanished(root.appendingPathComponent("none.jpg"))
    let vNoDisk = await FileStamp.vanished(root.appendingPathComponent("no-folder/none.jpg"))
    check(!vThere && vGone && !vNoDisk, "vanished: there=\(vThere) gone=\(vGone) no folder=\(vNoDisk)")
    let results = ["\(none)", "\(same)", "\(gone)", "\(taken == dStamp)", "\(missing == nil)", "\(there)", "\(notThere)"]
    check(results == ["unknown", "same", "gone", "true", "true", "true", "false"], "async answers: \(results)")
    // A disk connected at a folder, or inside one, is known from the mount table (#105). Only asked, nothing is deleted.
    check(MountTable.disk(at: root) == nil, "an ordinary folder is no disk")
    check(MountTable.disk(at: URL(fileURLWithPath: "/System/Volumes/Data")) == "Data", "a disk is known by its mount point")
    check(MountTable.disk(at: URL(fileURLWithPath: "/System/Volumes")) != nil, "and so is a folder with a disk inside")
    try? FileManager.default.removeItem(at: root)
    print(failures == 0 ? "all passed" : "\(failures) failed")
    exit(failures == 0 ? 0 : 1)
}
dispatchMain()
