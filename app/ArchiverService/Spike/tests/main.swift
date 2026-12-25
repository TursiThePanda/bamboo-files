import Foundation

// Test driver for scripts/archiver-tests.sh (BAM-29): calls the sandboxed archive service
// through the app's real ArchiverSession. Arguments: fixtures folder, other-volume folder or "-".
// ArchiveFormat stands in for the app's, which ArchiverClient only needs for `parts`.
enum ArchiveFormat {
    static func parts(of url: URL) -> [URL] {
        guard url.pathExtension == "001" else { return [url] }
        let stem = url.deletingPathExtension().path
        return (1...999).map { URL(fileURLWithPath: stem + String(format: ".%03d", $0)) }
            .prefix { FileManager.default.fileExists(atPath: $0.path) }
    }
}

let fixtures = URL(fileURLWithPath: CommandLine.arguments[1])
let other = CommandLine.arguments[2] == "-" ? nil : URL(fileURLWithPath: CommandLine.arguments[2])
let fm = FileManager.default
nonisolated(unsafe) var failures = 0

func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    print(ok ? "ok    " : "FAIL  ", name, ok ? "" : detail())
    if !ok { failures += 1 }
}

func text(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

/// Unpacks `name` from the fixtures; returns the outcome, keeping the session open for `body`.
func unpack(_ name: String, tool: Int = ArchiverTool.sevenZip, password: String? = nil, _ body: (ArchiverSession.Outcome) -> Void) {
    let s = ArchiverSession()
    defer { s.close() }
    guard s.prepare(fixtures.appendingPathComponent(name)) else { check("\(name): prepare", false, s.lastError); return }
    body(s.extract(tool: tool, password: password, cancelled: { false }))
}

func found(_ o: ArchiverSession.Outcome) -> URL? { if case .done(let u) = o { return u }; return nil }

// The system tools in the service: ditto for an unencrypted zip, tar for tar formats (7-Zip alone
// would only strip the .gz).
for (name, tool) in [("plain.zip", ArchiverTool.ditto), ("plain.tar.gz", ArchiverTool.tar)] {
    unpack(name, tool: tool) { o in
        let u = found(o)
        check("\(name) extracts (system tool)", u != nil && text(u!.appendingPathComponent("docs/hello.txt")) == "hello\n", "\(o)")
    }
}

// Normal archives with 7-Zip.
for name in ["plain.zip", "plain.7z", "split.7z.001", "plain.rar"] {
    guard fm.fileExists(atPath: fixtures.appendingPathComponent(name).path) else { print("skip  ", name, "(no fixture)"); continue }
    unpack(name) { o in
        let u = found(o)
        check("\(name) extracts", u != nil && text(u!.appendingPathComponent("docs/hello.txt")) == "hello\n", "\(o)")
    }
}

unpack("hardout.7z") { o in
    if case .failed(let m) = o { check("a hard link out of the folder is refused", m.contains("hard link"), m) } else { check("a hard link out of the folder is refused", false, "\(o)") }
}
unpack("hardin.7z") { o in
    let u = found(o)
    check("a hard link within the archive is fine", u != nil && text(u!.appendingPathComponent("b.txt")) == "x", "\(o)")
}

// Encrypted zip: needs a password, wrong then right.
do {
    let s = ArchiverSession()
    defer { s.close() }
    check("secret.zip prepare", s.prepare(fixtures.appendingPathComponent("secret.zip")), s.lastError)
    check("secret.zip is encrypted", s.isEncrypted() == true)
    if case .needsPassword = s.extract(password: "wrong", cancelled: { false }) { check("wrong password is refused", true) }
    else { check("wrong password is refused", false) }
    let o = s.extract(password: "pw", cancelled: { false })
    check("right password extracts", found(o).flatMap { text($0.appendingPathComponent("docs/hello.txt")) } == "hello\n", "\(o)")
}
do {
    let s = ArchiverSession()
    defer { s.close() }
    check("plain.zip prepare", s.prepare(fixtures.appendingPathComponent("plain.zip")), s.lastError)
    check("plain.zip is not encrypted", s.isEncrypted() == false)
}

// Hostile archives: nothing outside the session folder is written, and links are left as links.
let outside = fixtures.appendingPathComponent("outside")
for (file, tool) in [("evil.zip", ArchiverTool.sevenZip), ("evil.zip", ArchiverTool.ditto), ("evil.tar", ArchiverTool.sevenZip),
                     ("evil.tar", ArchiverTool.tar), ("evil.7z", ArchiverTool.sevenZip)] {
    guard fm.fileExists(atPath: fixtures.appendingPathComponent(file).path) else { print("skip  ", file, "(no fixture)"); continue }
    let name = file + (tool == ArchiverTool.ditto ? " (ditto)" : tool == ArchiverTool.tar ? " (tar)" : "")
    unpack(file, tool: tool) { o in
        // Whatever 7-Zip made of it (done or refused), the folder next to the archive stays clean.
        let leaked = ["escape.txt", "pwned.txt", "abs-escape.txt"].filter {
            fm.fileExists(atPath: outside.appendingPathComponent($0).path) || fm.fileExists(atPath: fixtures.appendingPathComponent($0).path)
        }
        check("\(name): nothing written outside", leaked.isEmpty, "\(leaked)")
        if let u = found(o) {
            // A link stays a link; it is never followed here (lstat only).
            let link = u.appendingPathComponent("link")
            if let dest = try? fm.destinationOfSymbolicLink(atPath: link.path) {
                print("note   \(name): link -> \(dest) (kept as a link)")
            }
            check("\(name): sentinel not copied in", !fm.fileExists(atPath: u.appendingPathComponent("link/secret.txt").path) || (try? fm.destinationOfSymbolicLink(atPath: link.path)) != nil)
        }
    }
}
check("sentinel untouched", text(outside.appendingPathComponent("secret.txt")) == "do not read\n")

// The sandbox itself (test build of the service only): no read of the sentinel, no write beside it.
do {
    let c = NSXPCConnection(serviceName: AppIdentity.sub("archiver"))
    c.remoteObjectInterface = NSXPCInterface(with: ArchiverProtocol.self)
    c.resume()
    let sem = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var result: (Bool, Bool)?
    guard let proxy = c.remoteObjectProxyWithErrorHandler({ @Sendable _ in sem.signal() }) as? ArchiverProtocol else {
        print("no service proxy"); exit(1)
    }
    proxy.probe(path: outside.appendingPathComponent("secret.txt").path) { @Sendable r, w in result = (r, w); sem.signal() }
    _ = sem.wait(timeout: .now() + 10)
    check("service cannot read outside its container", result?.0 == false, "\(String(describing: result))")
    check("service cannot write outside its container", result?.1 == false, "\(String(describing: result))")
    c.invalidate()
}

// Another disk: the result is moved there by the app (a copy across volumes).
if let other {
    unpack("plain.zip") { o in
        guard let u = found(o) else { check("other volume: extract", false); return }
        let target = other.appendingPathComponent("bamboo-archiver-test-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: target) }
        do {
            try fm.moveItem(at: u, to: target)
            check("move to another volume", text(target.appendingPathComponent("docs/hello.txt")) == "hello\n")
        } catch { check("move to another volume", false, "\(error)") }
    }
}

// Cancel, and the service killed in the middle; then a fresh session still works.
if fm.fileExists(atPath: fixtures.appendingPathComponent("big.7z").path) {
    do {
        let s = ArchiverSession()
        check("big.7z prepare", s.prepare(fixtures.appendingPathComponent("big.7z")), s.lastError)
        let start = Date()
        let o = s.extract(password: nil, cancelled: { Date().timeIntervalSince(start) > 0.15 })
        if case .cancelled = o { check("cancel stops the extraction", true) } else { check("cancel stops the extraction", false, "\(o)") }
        s.close()
    }
    do {
        let s = ArchiverSession()
        _ = s.prepare(fixtures.appendingPathComponent("big.7z"))
        let killed = DispatchSemaphore(value: 0)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.15) {
            let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/pkill"); p.arguments = ["-9", "-f", "Bamboo Archiver"]
            try? p.run(); p.waitUntilExit()
            killed.signal()
        }
        let o = s.extract(password: nil, cancelled: { false })
        if case .failed = o { check("killed service gives a failure, not a hang", true) } else { check("killed service gives a failure, not a hang", false, "\(o)") }
        s.close()
        _ = killed.wait(timeout: .now() + 10)   // the kill must not land on the next test
    }
    unpack("plain.zip") { o in check("service works again after being killed", found(o) != nil, "\(o)") }
}

print(failures == 0 ? "ALL OK" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
