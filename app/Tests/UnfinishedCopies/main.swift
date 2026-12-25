import Foundation

// Run with scripts/test.sh. Temporary names of copies, and what a crash left of them (#59).

nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}
nonisolated(unsafe) let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent("unfinished-\(UUID().uuidString)")
let notes = root.appendingPathComponent("notes"), a = root.appendingPathComponent("a"), b = root.appendingPathComponent("b č")
for folder in [a, b] { try fm.createDirectory(at: folder, withIntermediateDirectories: true) }
func write(_ url: URL, _ text: String = "x") { try? text.write(to: url, atomically: false, encoding: .utf8) }
func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
func names(_ url: URL) -> [String] { ((try? fm.contentsOfDirectory(atPath: url.path)) ?? []).sorted() }
func sh(_ command: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", command]
    guard (try? process.run()) != nil else { return }
    process.waitUntilExit()
}

// A job that ends leaves no note.
let job = UnfinishedCopies(notes: notes)
let one = job.name(beside: a.appendingPathComponent("photo.jpg")), two = job.name(beside: a.appendingPathComponent("photo.jpg"))
check(one != two && one.deletingLastPathComponent().path == a.path && one.lastPathComponent.hasPrefix("."), "every name is new, hidden and beside the target")
check(names(notes).count == 1, "the folder is noted before anything is written")
job.finished()
check(names(notes).isEmpty, "the note goes with the job")

// A crash: the notes and the parts stay.
let crashed = UnfinishedCopies(notes: notes), running = UnfinishedCopies(notes: notes)
let left = crashed.name(beside: a.appendingPathComponent("film.mov")), leftFolder = crashed.name(beside: b.appendingPathComponent("folder"))
let inWork = running.name(beside: a.appendingPathComponent("other.mov"))
write(left); write(inWork)
try fm.createDirectory(at: leftFolder.appendingPathComponent("read only"), withIntermediateDirectories: true)
write(leftFolder.appendingPathComponent("read only/f.txt")); write(leftFolder.appendingPathComponent("locked.txt"))
sh("chmod 555 '\(leftFolder.path)/read only'; chflags uchg '\(leftFolder.path)/locked.txt'; chmod +a 'everyone deny delete' '\(leftFolder.path)'")
let mine = a.appendingPathComponent(".bamboo-part-mine"), final = a.appendingPathComponent("film.mov")
write(mine); write(final, "older")
let all = names(notes).map { notes.appendingPathComponent($0) }
let dead = all.filter { $0.lastPathComponent.hasSuffix(left.lastPathComponent.split(separator: "-")[2]) }
check(dead.count == 1, "the note is found by the token")
UnfinishedCopies.clean(dead)
check(!fm.fileExists(atPath: left.path) && names(b).isEmpty, "what the crashed copy left is removed, with locked and read-only items in it (\(names(b)))")
check(fm.fileExists(atPath: inWork.path) && fm.fileExists(atPath: mine.path) && read(final) == "older", "nothing else is: another job's part, a file of a similar name, the item under the final name")
check(names(notes).count == 1, "its note goes, the other one stays")

// A part that could not be removed is left to the next start; a finished copy that is all there is never.
let stuck = UnfinishedCopies(notes: notes); _ = stuck.name(beside: a.appendingPathComponent("s")); stuck.removeLater(); stuck.finished()
check(names(notes).count == 2, "what could not be removed keeps its note")
let only = UnfinishedCopies(notes: notes); _ = only.name(beside: a.appendingPathComponent("o")); only.removeLater(); only.keep(); only.finished()
check(names(notes).count == 2, "a finished copy that must stay does not")
names(notes).filter { name in !all.contains { $0.lastPathComponent == name } }.forEach { try? fm.removeItem(at: notes.appendingPathComponent($0)) }

// The note of a folder that is not there waits.
let away = UnfinishedCopies(notes: notes)
_ = away.name(beside: root.appendingPathComponent("not connected/x"))
let waiting = names(notes).map { notes.appendingPathComponent($0) }
UnfinishedCopies.clean(waiting.filter { $0.lastPathComponent != all.first { !dead.contains($0) }?.lastPathComponent })
check(names(notes).count == 2, "a disk that is not connected: the note is kept for the next start")

// Which notes are of a run that is gone.
write(notes.appendingPathComponent("999999-abcdef01")); write(notes.appendingPathComponent("4242-abcdef02")); write(notes.appendingPathComponent("junk"))
let old = UnfinishedCopies.abandoned(in: notes) { $0 == 4242 }.map(\.lastPathComponent)
check(old.contains("999999-abcdef01") && !old.contains("4242-abcdef02") && !old.contains("junk"), "a run that still lives keeps its notes (\(old))")

// Giving the name.
let part = a.appendingPathComponent(".p"), target = a.appendingPathComponent("t.txt")
write(part, "new")
do { try UnfinishedCopies.rename(part, to: final); check(false, "a taken name is refused") } catch {
    check(error is UnfinishedCopies.NameTaken && read(final) == "older" && read(part) == "new", "a taken name is refused and both files stay")
}
sh("chmod +a 'everyone deny delete' '\(part.path)'; chflags uchg '\(part.path)'")
do { try UnfinishedCopies.rename(part, to: target) } catch { check(false, "a locked file with an access list gets its name (\(error))") }
var info = stat()
lstat(target.path, &info)
let list = acl_get_link_np(target.path, ACL_TYPE_EXTENDED)
check(read(target) == "new" && info.st_flags & UInt32(UF_IMMUTABLE) != 0 && list != nil, "a locked file with an access list gets its name and keeps both")
let folder = a.appendingPathComponent(".d"), folderTarget = a.appendingPathComponent("d")
try fm.createDirectory(at: folder, withIntermediateDirectories: false)
sh("chmod 555 '\(folder.path)'")
try? UnfinishedCopies.rename(folder, to: folderTarget)
check(names(a).contains("d"), "a read-only folder gets its name")

UnfinishedCopies.remove(root)
check(!fm.fileExists(atPath: root.path), "everything is cleaned up")
if failures > 0 { print("\(failures) failed"); exit(1) }
print("unfinished copies: all passed")
