import Foundation

// Run with scripts/test.sh. The limit for copies of opened server files (#13).

nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}
nonisolated(unsafe) let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent("cache-\(UUID().uuidString)")
func copy(_ place: String, days: Double, name: String = "f.bin") -> URL {
    let url = root.appendingPathComponent(place).appendingPathComponent(name)
    try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? Data(count: 100_000).write(to: url)
    try? fm.setAttributes([.modificationDate: Date().addingTimeInterval(-days * 86_400)], ofItemAtPath: url.deletingLastPathComponent().path)
    return url
}
func there(_ url: URL) -> Bool { fm.fileExists(atPath: url.path) }
let oldest = copy("sftp/server/aaaaaaaaaaaaaaaa", days: 9), older = copy("s3/server/bbbbbbbbbbbbbbbb", days: 8)
let edited = copy("ftp/server/cccccccccccccccc", days: 20), today = copy("mtp/phone/dddddddddddddddd", days: 0.1)
let newer = copy("sftp/server/eeeeeeeeeeeeeeee", days: 3)
let coming = copy("sftp/server/ffffffffffffffff/new-1234", days: 30)
try? fm.setAttributes([.modificationDate: Date().addingTimeInterval(-30 * 86_400)], ofItemAtPath: coming.deletingLastPathComponent().deletingLastPathComponent().path)
let foreign = copy("thumbnails/server/1111111111111111", days: 99), odd = copy("sftp/server/notes", days: 99)

check(ServerFileCache.trim(root, limit: 10_000_000, keep: []).isEmpty, "nothing goes while everything fits")
let removed = ServerFileCache.trim(root, limit: 350_000, keep: [edited.path])
check(!there(oldest) && !there(older) && there(newer), "the copies used longest ago go, until the rest fits (\(removed.map(\.lastPathComponent)))")
check(there(edited), "a copy with an edit stays, however old")
check(there(foreign) && there(odd), "other caches are not touched")
ServerFileCache.trim(root, limit: 0, keep: [edited.path])
check(there(today) && there(coming) && there(edited) && !there(newer), "what was used today, what is being fetched and edits stay even over the limit")
ServerFileCache.touch(edited)
let date = (try? fm.attributesOfItem(atPath: edited.deletingLastPathComponent().path))?[.modificationDate] as? Date
check(date.map { Date().timeIntervalSince($0) < 5 } ?? false, "opening a copy again makes it new")
try? fm.removeItem(at: root)
if failures > 0 { print("\(failures) failed"); exit(1) }
print("server file cache: all passed")
