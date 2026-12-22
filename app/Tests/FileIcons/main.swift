import AppKit

// BAM-147: drawing a cell never waits for a file's icon; a slow loader only delays the real icon.
nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok   \(what)" : "FAIL \(what)"); if !ok { failures += 1 } }

nonisolated(unsafe) var asked = 0
let askedLock = NSLock()
func askedNow() -> Int { askedLock.withLock { asked } }
FileIcons.loader = { _ in
    askedLock.lock(); asked += 1; askedLock.unlock()
    Thread.sleep(forTimeInterval: 1)   // a share that answers slowly
    return NSImage(size: NSSize(width: 8, height: 8))
}

// What a cell does when drawn: the quick icon and the memory lookup. Both must be instant while
// real icons are loading.
let t0 = Date()
let loading = (0..<6).map { i in Task { await FileIcons.real(path: "/nas/p\(i).jpg", modified: nil) } }
try? await Task.sleep(nanoseconds: 100_000_000)
let d0 = Date()
for name in ["a.jpg", "b.pdf", "c.txt", "d"] { _ = FileIcons.quick(name: name, isDirectory: false, isPackage: false) }
_ = FileIcons.quick(name: "Folder", isDirectory: true, isPackage: false)
_ = FileIcons.quick(name: "X.app", isDirectory: true, isPackage: true)
_ = FileIcons.cached(path: "/nas/p0.jpg", modified: nil)
let drawTime = Date().timeIntervalSince(d0)
check(drawTime < 0.2, "drawing asks no file while the loader is slow (\(Int(drawTime * 1000)) ms)")
check(FileIcons.cached(path: "/nas/p0.jpg", modified: nil) == nil, "not loaded yet: the quick icon is shown")

// At most `slots` loads at once.
let early = askedNow()
check(early == FileIcons.slots, "only \(FileIcons.slots) loads at a time (\(early))")

for task in loading { _ = await task.value }
check(asked == 6, "all six loaded in the end (\(asked))")
check(FileIcons.cached(path: "/nas/p0.jpg", modified: nil) != nil, "loaded icon is cached")
let again = Date()
_ = await FileIcons.real(path: "/nas/p0.jpg", modified: nil)
check(Date().timeIntervalSince(again) < 0.2 && asked == 6, "a cached icon comes at once, with no new question")

// A row that scrolled away leaves the line: its path is never asked.
let slow = (0..<3).map { i in Task { await FileIcons.real(path: "/nas/q\(i).jpg", modified: nil) } }
try? await Task.sleep(nanoseconds: 100_000_000)
let away = Task { await FileIcons.real(path: "/nas/away.jpg", modified: nil) }
try? await Task.sleep(nanoseconds: 100_000_000)
away.cancel()
check(await away.value == nil, "cancelled waiter returns nil")
for task in slow { _ = await task.value }
check(FileIcons.cached(path: "/nas/away.jpg", modified: nil) == nil && asked == 9, "cancelled waiter never asked the file (\(asked))")

// A cell with a picture never asks for the real icon; folders ask at once; files with no picture ask.
check(!FileIcons.asksForRealIcon(isDirectory: false, gotPicture: true), "file with a picture: no icon request")
check(FileIcons.asksForRealIcon(isDirectory: false, gotPicture: false), "file without a picture: icon request")
check(FileIcons.asksForRealIcon(isDirectory: true, gotPicture: false), "folder: icon request")

// A new modification date on the same path asks again; the old icon is not served for it.
let d1 = Date(timeIntervalSinceReferenceDate: 1000), d2 = Date(timeIntervalSinceReferenceDate: 2000)
_ = await FileIcons.real(path: "/nas/dir", modified: d1)
let before = askedNow()
check(FileIcons.cached(path: "/nas/dir", modified: d1) != nil && FileIcons.cached(path: "/nas/dir", modified: d2) == nil, "cache is keyed by the modification date")
_ = await FileIcons.real(path: "/nas/dir", modified: d2)
check(askedNow() == before + 1, "a changed folder asks again")

// A place that does not answer is given up after the timeout, holds up only itself, and its
// threads are bounded.
FileIcons.loader = { path in
    askedLock.lock(); asked += 1; askedLock.unlock()
    if path.hasPrefix("/Volumes/Asleep/") { Thread.sleep(forTimeInterval: 3) }
    return NSImage(size: NSSize(width: 8, height: 8))
}
FileIcons.timeout = 0.3
check(FileIcons.place(of: "/Volumes/Asleep/a/b.jpg") == "/Volumes/Asleep" && FileIcons.place(of: "/Users/x/a.jpg") == "/", "place of a path")
let t1 = Date()
let stuckTasks = (0..<8).map { i in Task { await FileIcons.real(path: "/Volumes/Asleep/f\(i).jpg", modified: nil) } }
try? await Task.sleep(nanoseconds: 100_000_000)
let local = Date()
let localIcon = await FileIcons.real(path: "/Users/x/local.jpg", modified: nil)
check(localIcon != nil && Date().timeIntervalSince(local) < 0.25, "a sleeping disk does not hold up the local disk")
var gaveUp = 0
for task in stuckTasks { if await task.value == nil { gaveUp += 1 } }
check(gaveUp == 8, "every question to the sleeping disk is given up (\(gaveUp))")
check(Date().timeIntervalSince(t1) < 2.5, "given up after the timeout, not after the answer (\(Int(Date().timeIntervalSince(t1) * 1000)) ms)")
check(FileIcons.cached(path: "/Volumes/Asleep/f0.jpg", modified: nil) == nil, "a given-up question is not cached")
check(FileIcons.stuckCount(place: "/Volumes/Asleep") <= FileIcons.maxStuck, "stuck threads are bounded (\(FileIcons.stuckCount(place: "/Volumes/Asleep")))")

// A late answer of a given-up question is kept for the next draw, and the stuck count drains.
try? await Task.sleep(nanoseconds: 3_500_000_000)
check(FileIcons.cached(path: "/Volumes/Asleep/f0.jpg", modified: nil) != nil, "a late answer is cached by the thread")
check(FileIcons.stuckCount(place: "/Volumes/Asleep") == 0, "stuck count drains when the threads return (\(FileIcons.stuckCount(place: "/Volumes/Asleep")))")

// A slow but answering place: cancelled running questions keep their place until they answer, so
// quick scrolling cannot fill the stuck count and starve the cells that are visible afterwards.
FileIcons.timeout = 10
FileIcons.loader = { _ in
    Thread.sleep(forTimeInterval: 1)
    return NSImage(size: NSSize(width: 8, height: 8))
}
for wave in 0..<2 {
    let batch = (0..<3).map { i in Task { await FileIcons.real(path: "/Volumes/Slow/w\(wave)-\(i).jpg", modified: nil) } }
    try? await Task.sleep(nanoseconds: 100_000_000)
    for task in batch { task.cancel() }
    for task in batch { _ = await task.value }
}
let visible = await FileIcons.real(path: "/Volumes/Slow/visible.jpg", modified: nil)
check(visible != nil, "after quick scrolling a visible cell still gets its icon on a slow place")

// A manual reload forgets real icons and bumps the generation cells watch.
let gen0 = FileIcons.generation
check(FileIcons.cached(path: "/Volumes/Slow/visible.jpg", modified: nil) != nil, "icon cached before reload")
FileIcons.forgetReal()
check(FileIcons.cached(path: "/Volumes/Slow/visible.jpg", modified: nil) == nil && FileIcons.generation == gen0 + 1, "forgetReal empties the cache and bumps the generation")

// BAM-148: a late answer is written only into a cell that still shows the file it was asked for.
let fa = URL(fileURLWithPath: "/Volumes/Slow/a.txt"), fb = URL(fileURLWithPath: "/Volumes/Slow/b.txt")
check(FileIcons.mayWrite(asked: fa, shown: fa, cellIsAtRow: true), "same file, same cell: written")
check(!FileIcons.mayWrite(asked: fa, shown: fb, cellIsAtRow: true), "cell now holds another file: not written")
check(!FileIcons.mayWrite(asked: fa, shown: nil, cellIsAtRow: true), "row gone: not written")
check(!FileIcons.mayWrite(asked: fa, shown: fa, cellIsAtRow: false), "cell left the row: not written")

// Drawing only reads the cache: a slow load running does not hold it.
FileIcons.loader = { _ in askedLock.lock(); asked += 1; askedLock.unlock(); Thread.sleep(forTimeInterval: 1); return NSImage(size: NSSize(width: 8, height: 8)) }
let askedBeforeDraw = askedNow()
let pending = Task { await FileIcons.real(path: "/Volumes/Slow/draw.txt", modified: nil) }
// BAM-150: ask only once the loader is really running (the Task above may not have started yet).
var waited = 0
while askedNow() == askedBeforeDraw && waited < 200 { try? await Task.sleep(nanoseconds: 10_000_000); waited += 1 }
check(askedNow() == askedBeforeDraw + 1, "the slow load is running before the cache is asked")
let tDraw = Date()
let draw = FileIcons.cached(path: "/Volumes/Slow/draw.txt", modified: nil)
check(draw == nil && Date().timeIntervalSince(tDraw) < 0.2, "asking the cache while a slow load runs returns at once")
_ = await pending.value

// BAM-150: a late answer for one path is never served for another path (a view that moved on
// to another file asks the cache under its own key).
FileIcons.loader = { _ in Thread.sleep(forTimeInterval: 0.5); return NSImage(size: NSSize(width: 8, height: 8)) }
let lateA = Task { await FileIcons.real(path: "/Volumes/Late/a", modified: nil) }
check(FileIcons.cached(path: "/Volumes/Late/b", modified: nil) == nil, "another file has no icon while a is loading")
_ = await lateA.value
check(FileIcons.cached(path: "/Volumes/Late/a", modified: nil) != nil && FileIcons.cached(path: "/Volumes/Late/b", modified: nil) == nil, "the late answer is kept for its own path only")

// BAM-150: the package flag is asked on the load thread, kept per path and date, and forgotten on reload.
FileIcons.loader = { _ in NSImage(size: NSSize(width: 8, height: 8)) }
FileIcons.packageCheck = { $0.hasSuffix(".app") }
_ = await FileIcons.real(path: "/Volumes/Pkg/X.app", modified: nil, withPackageFlag: true)
_ = await FileIcons.real(path: "/Volumes/Pkg/dir", modified: nil, withPackageFlag: true)
check(FileIcons.cachedIsPackage(path: "/Volumes/Pkg/X.app", modified: nil) == true && FileIcons.cachedIsPackage(path: "/Volumes/Pkg/dir", modified: nil) == false, "package flag is cached beside the icon")
check(FileIcons.cachedIsPackage(path: "/Volumes/Pkg/other", modified: nil) == nil, "no flag for a path never loaded with it")
// An icon cached without the flag (grid) is loaded again when the flag is wanted.
_ = await FileIcons.real(path: "/Volumes/Pkg/plain", modified: nil)
let beforeFlag = askedNow()
_ = await FileIcons.real(path: "/Volumes/Pkg/plain", modified: nil, withPackageFlag: true)
check(FileIcons.cachedIsPackage(path: "/Volumes/Pkg/plain", modified: nil) == false, "an icon cached without the flag gets it when asked for")
FileIcons.forgetReal()
check(FileIcons.cachedIsPackage(path: "/Volumes/Pkg/X.app", modified: nil) == nil, "forgetReal forgets the package flags too")
_ = beforeFlag

// BAM-150: a sleeping place (icon or package question) does not hold up another one.
FileIcons.timeout = 0.3
FileIcons.loader = { path in if path.hasPrefix("/Volumes/Gone/") { Thread.sleep(forTimeInterval: 2) }; return NSImage(size: NSSize(width: 8, height: 8)) }
let goneTask = Task { await FileIcons.real(path: "/Volumes/Gone/x", modified: nil, withPackageFlag: true) }
let tOther = Date()
let other = await FileIcons.real(path: "/Volumes/Fine/x", modified: nil, withPackageFlag: true)
check(other != nil && Date().timeIntervalSince(tOther) < 0.25, "a sleeping volume does not delay another volume's icon")
check(await goneTask.value == nil, "the sleeping volume's question is given up")

print(failures == 0 ? "ALL OK" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
