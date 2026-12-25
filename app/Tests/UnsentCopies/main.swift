import Foundation

// Run with scripts/test.sh. Compiled with app/Sources/UnsentCopies.swift; the two names below stand in
// for the app's own (only UnsentCopies.standard uses them).
enum AppIdentity { static let id = "test" }
enum RemoteFiles { static let cacheRoot = URL(fileURLWithPath: "/nowhere") }

nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}
nonisolated(unsafe) let fm = FileManager.default   // one thread
let root = fm.temporaryDirectory.appendingPathComponent("bamboo-unsent-\(UUID().uuidString)")
let copies = UnsentCopies(cache: root.appendingPathComponent("Caches"), store: root.appendingPathComponent("Support/Unsent Edits"))
let local = root.appendingPathComponent("Caches/sftp/host/0123/site.html")
func write(_ text: String) {
    do {
        try fm.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: local)
    } catch { print("FAIL cannot write: \(error)"); exit(1) }
}
func text(_ url: URL?) -> String? { url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } }
func date(_ url: URL) -> Date? { ((try? fm.attributesOfItem(atPath: url.path)) ?? [:])[.modificationDate] as? Date }

write("one")
check(!copies.isKept(local) && !copies.restore(local), "nothing is kept at first")
try? copies.keep(local)
check(copies.isKept(local) && text(copies.place(of: local)) == "one", "an edit gets a second copy")
write("two!")
check(!copies.isKept(local), "a newer save is seen")
try? copies.keep(local)
check(text(copies.place(of: local)) == "two!", "and takes the place of the older one")
check(!copies.restore(local) && text(local) == "two!", "a file that is there is never written over")
let before = date(local)
try? fm.removeItem(at: root.appendingPathComponent("Caches"))
check(copies.restore(local) && text(local) == "two!" && date(local) == before, "after the cache was cleared the edit is back, with its date")
// The cache cannot be written to: nothing half there, and the second copy stays
try? fm.removeItem(at: local)
chmod(local.deletingLastPathComponent().path, 0o555)
check(!copies.restore(local) && copies.exists(local) && text(copies.place(of: local)) == "two!", "when it cannot be put back, the second copy stays")
chmod(local.deletingLastPathComponent().path, 0o755)
check(copies.restore(local) && text(local) == "two!" && ((try? fm.contentsOfDirectory(atPath: local.deletingLastPathComponent().path)) ?? []) == ["site.html"], "and is put back at the next try, with nothing beside it")
copies.drop(local)
check(!copies.exists(local) && !fm.fileExists(atPath: copies.store.path) && text(local) == "two!", "once sent, the second copy and its folders are gone, the first one stays")
check(copies.place(of: root.appendingPathComponent("elsewhere/a.txt")) == nil, "a file outside the cache is left alone")
check(copies.place(of: root.appendingPathComponent("Caches/../elsewhere/a.txt")) == nil, "nor one that leaves it with ..")
try? fm.removeItem(at: root)
if failures > 0 { print("\(failures) FAILED"); exit(1) }
print("all UnsentCopies tests passed")
