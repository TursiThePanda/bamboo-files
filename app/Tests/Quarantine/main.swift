import Foundation

// The mark of a downloaded archive reaches read-only and locked members too (#114), and their permissions stay.

enum PhoneService { static var isInstalledCopy: Bool { false } }
nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok   \(what)" : "FAIL \(what)"); if !ok { failures += 1 } }
let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent("bamboo-quarantine-\(UUID().uuidString)")
let app = root.appendingPathComponent("out/Tool.app"), script = app.appendingPathComponent("run"), locked = root.appendingPathComponent("out/locked")
try? fm.createDirectory(at: app, withIntermediateDirectories: true)
let archive = root.appendingPathComponent("a.zip")
for f in [archive, script, locked] { try? Data("x".utf8).write(to: f) }
try? fm.createSymbolicLink(at: root.appendingPathComponent("out/link"), withDestinationURL: script)
Quarantine.mark(archive)
chmod(script.path, 0o444); chmod(app.path, 0o555); chflags(locked.path, UInt32(UF_IMMUTABLE))
func info(_ u: URL) -> stat { var s = stat(); lstat(u.path, &s); return s }
let failed = Quarantine.copy(from: archive, to: root.appendingPathComponent("out"))
check(failed.isEmpty, "everything could be marked (\(failed))")
let mark = Quarantine.get(archive)
check(mark != nil && [script, app, locked].allSatisfy { Quarantine.get($0) == mark }, "a read-only file, a read-only folder and a locked file have the mark")
check(info(script).st_mode & 0o7777 == 0o444 && info(app).st_mode & 0o7777 == 0o555 && info(locked).st_flags & UInt32(UF_IMMUTABLE) != 0, "their permissions and the lock are as they were")
chflags(locked.path, 0); chmod(app.path, 0o755); try? fm.removeItem(at: root)
print(failures == 0 ? "all Quarantine tests passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
