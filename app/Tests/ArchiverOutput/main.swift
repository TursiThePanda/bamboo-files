import Foundation

// Run with scripts/test.sh. Compiled together with app/Sources/ArchiverOutput.swift only.

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

let fm = FileManager.default
guard CommandLine.arguments.count > 1 else { print("usage: tests <scratch folder>"); exit(1) }
let scratch = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("archiver-output")
let id = UUID().uuidString
let session = scratch.appendingPathComponent("bamboo-archiver/\(id)")
do {
    try fm.createDirectory(at: session.appendingPathComponent("out"), withIntermediateDirectories: true)
    try fm.createDirectory(at: scratch.appendingPathComponent("elsewhere"), withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: scratch.appendingPathComponent("bamboo-archiver/\(UUID().uuidString)"),
                              withDestinationURL: scratch.appendingPathComponent("elsewhere"))
} catch { print("setup failed: \(error)"); exit(1) }

check(ArchiverOutput.isServiceOutput(session.appendingPathComponent("out")), "the service's own output folder is accepted")
check(!ArchiverOutput.isServiceOutput(URL(fileURLWithPath: NSHomeDirectory())), "the home folder is refused")
check(!ArchiverOutput.isServiceOutput(URL(fileURLWithPath: "/")), "the root is refused")
check(!ArchiverOutput.isServiceOutput(session), "the session folder itself is refused")
check(!ArchiverOutput.isServiceOutput(scratch.appendingPathComponent("elsewhere")), "a folder outside the service folder is refused")
check(!ArchiverOutput.isServiceOutput(session.appendingPathComponent("out/../in")), "a path with .. that leaves out is refused")
check(!ArchiverOutput.isServiceOutput(session.appendingPathComponent("out/..")), "a path with .. to the session folder is refused")
// A link named like a session whose "out" is somewhere else: resolved first, so refused.
let link = scratch.appendingPathComponent("bamboo-archiver").appendingPathComponent(
    (try? fm.contentsOfDirectory(atPath: scratch.appendingPathComponent("bamboo-archiver").path).first { $0 != id }) ?? "x")
try? fm.createDirectory(at: scratch.appendingPathComponent("elsewhere/out"), withIntermediateDirectories: true)
check(!ArchiverOutput.isServiceOutput(link.appendingPathComponent("out")), "a session link that leads elsewhere is refused")

try? fm.removeItem(at: scratch)
if failures > 0 { print("\(failures) failed"); exit(1) }
print("all passed")
