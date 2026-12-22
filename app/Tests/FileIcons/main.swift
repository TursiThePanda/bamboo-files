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
let loading = (0..<6).map { i in Task { await FileIcons.real(path: "/nas/p\(i).jpg") } }
try? await Task.sleep(nanoseconds: 100_000_000)
let d0 = Date()
for name in ["a.jpg", "b.pdf", "c.txt", "d"] { _ = FileIcons.quick(name: name, isDirectory: false, isPackage: false) }
_ = FileIcons.quick(name: "Folder", isDirectory: true, isPackage: false)
_ = FileIcons.quick(name: "X.app", isDirectory: true, isPackage: true)
_ = FileIcons.cached(path: "/nas/p0.jpg")
let drawTime = Date().timeIntervalSince(d0)
check(drawTime < 0.2, "drawing asks no file while the loader is slow (\(Int(drawTime * 1000)) ms)")
check(FileIcons.cached(path: "/nas/p0.jpg") == nil, "not loaded yet: the quick icon is shown")

// At most `slots` loads at once.
let early = askedNow()
check(early == FileIcons.slots, "only \(FileIcons.slots) loads at a time (\(early))")

for task in loading { _ = await task.value }
check(asked == 6, "all six loaded in the end (\(asked))")
check(FileIcons.cached(path: "/nas/p0.jpg") != nil, "loaded icon is cached")
let again = Date()
_ = await FileIcons.real(path: "/nas/p0.jpg")
check(Date().timeIntervalSince(again) < 0.2 && asked == 6, "a cached icon comes at once, with no new question")

// A row that scrolled away leaves the line: its path is never asked.
let slow = (0..<3).map { i in Task { await FileIcons.real(path: "/nas/q\(i).jpg") } }
try? await Task.sleep(nanoseconds: 100_000_000)
let away = Task { await FileIcons.real(path: "/nas/away.jpg") }
try? await Task.sleep(nanoseconds: 100_000_000)
away.cancel()
check(await away.value == nil, "cancelled waiter returns nil")
for task in slow { _ = await task.value }
check(FileIcons.cached(path: "/nas/away.jpg") == nil && asked == 9, "cancelled waiter never asked the file (\(asked))")

// A cell with a picture never asks for the real icon; folders ask at once; files with no picture ask.
check(!FileIcons.asksForRealIcon(isDirectory: false, gotPicture: true), "file with a picture: no icon request")
check(FileIcons.asksForRealIcon(isDirectory: false, gotPicture: false), "file without a picture: icon request")
check(FileIcons.asksForRealIcon(isDirectory: true, gotPicture: false), "folder: icon request")

print(failures == 0 ? "ALL OK" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
