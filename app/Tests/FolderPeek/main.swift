import Foundation

// Which files stand in a folder's icon, and which folders are left alone.
nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok   \(what)" : "FAIL \(what)"); if !ok { failures += 1 } }

check(FolderPeek.ordered(["b.pdf", "10.jpg", "song.mp3", "2.jpg", "x.zip", ".hidden.jpg", "film.mov", "noext"])
      == ["2.jpg", "10.jpg", "film.mov", "b.pdf", "song.mp3"], "pictures and films, documents, music; nothing else")

let home = "/Users/me"
check(FolderPeek.isGuarded(home + "/Documents", home: home) && FolderPeek.isGuarded(home + "/Documents/a/b", home: home)
      && FolderPeek.isGuarded("/Volumes/USB", home: home), "places macOS asks about")
check(!FolderPeek.isGuarded(home + "/Documents2", home: home) && !FolderPeek.isGuarded(home + "/Pictures/a", home: home), "other places")

let mounts: [String: MountTable.Entry] = ["/": .init(type: "apfs", from: "/dev/disk3s1"), "/Volumes/nas": .init(type: "smbfs", from: "//me@nas/home"),
                                          "/Volumes/usb": .init(type: "exfat", from: "/dev/disk5s1"),
                                          "/Volumes/phone": .init(type: "macfuse", from: "phone@macfuse0")]
check(FolderPeek.place(of: "/Users/me/x", mounts: mounts) == .disk && FolderPeek.place(of: "/Volumes/usb/x", mounts: mounts) == .disk, "disks of this Mac")
check(FolderPeek.place(of: "/Volumes/nas/x", mounts: mounts) == .share, "a folder on a share")
check(FolderPeek.place(of: "/Volumes/nas", mounts: mounts) == .other, "the share itself is not woken for its icon")
check(FolderPeek.place(of: "/Volumes/phone/x", mounts: mounts) == .other, "other mounts are left alone")

let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent("folder-peek-\(UUID().uuidString)")
@MainActor func folder(_ name: String, _ files: [String]) -> String {
    let url = root.appendingPathComponent(name)
    do {
        try fm.createDirectory(at: url, withIntermediateDirectories: true)
        for file in files { try Data("x".utf8).write(to: url.appendingPathComponent(file)) }
    } catch { print("FAIL cannot make \(name): \(error)"); exit(1) }
    return url.path
}
@MainActor func names(_ path: String, _ limit: Int = 4) -> [String] { FolderPeek.look(in: path, limit: limit).files.map { $0.url.lastPathComponent } }

let mixed = folder("mixed", ["b.txt", "a.png", "c.png", "z.bin"])
check(names(mixed) == ["a.png", "c.png", "b.txt"], "files of a real folder")
check(names(mixed, 1) == ["a.png"], "no more than asked for")
check(names(folder("empty", [])).isEmpty, "an empty folder keeps its icon")
check(names(folder("signed", ["a.png", ".localized"])).isEmpty, "a folder of the system keeps its sign")
func hasFolders(_ path: String) -> Bool { FolderPeek.look(in: path, limit: 2).hasFolders }
check(!hasFolders(mixed), "no folder inside")
let app = folder("apps", ["a.png"])
_ = folder("apps/Some.app", []); _ = folder("apps/.git", []); _ = folder("apps/@eaDir", [])
check(!hasFolders(app), "an app and a hidden folder are not folders to show")
_ = folder("apps/inner v1.2", [])
check(hasFolders(app) && names(app) == ["a.png"], "a folder inside beside a file")
let custom = folder("custom", ["a.png"])
var info = [UInt8](repeating: 0, count: 32); info[8] = 0x04
check(setxattr(custom, "com.apple.FinderInfo", &info, 32, 0, 0) == 0 && names(custom).isEmpty, "a folder with an icon of its own keeps it")
let emoji = folder("emoji", ["a.png"])
check(setxattr(emoji, "com.apple.icon.folder#S", "{}", 2, 0, 0) == 0 && names(emoji).isEmpty, "a folder with a symbol keeps it")
let link = root.appendingPathComponent("link").path
check(symlink(mixed, link) == 0 && names(link).isEmpty, "a link is not followed")
check(symlink(mixed + "/a.png", custom + "/l.png") == 0 && names(mixed + "/missing").isEmpty, "a folder that is gone")
check(FolderPeek.maxEntries > 0, "reading stops somewhere")
try? fm.removeItem(at: root)
exit(failures == 0 ? 0 : 1)
