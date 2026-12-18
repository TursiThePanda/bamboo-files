import Foundation

// Run with scripts/test.sh. RemoteSearch against a fake server that is a dictionary of folders.

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

/// Folder path -> names inside; a name ending in "/" is a folder, "@" a symlink to a folder.
final class FakeServer: @unchecked Sendable {
    private let lock = NSLock()
    var tree: [String: [String]]
    var failing: [String: Error] = [:]
    var slow: [String: TimeInterval] = [:]
    private var listed: [String] = []
    private var active = 0
    private(set) var maxActive = 0
    var onList: (@Sendable (String) -> Void)?

    init(_ tree: [String: [String]]) { self.tree = tree }

    func list(_ path: String) throws -> [RemoteEntry] {
        lock.lock(); listed.append(path); active += 1; maxActive = max(maxActive, active); lock.unlock()
        defer { lock.lock(); active -= 1; lock.unlock() }
        onList?(path)
        if let s = slow[path] { Thread.sleep(forTimeInterval: s) }
        if let e = failing[path] { throw e }
        guard let names = tree[path] else { throw RemoteError.status(2, "No such file") }
        return names.map { raw in
            var a = RemoteAttributes()
            var name = raw
            if raw.hasSuffix("/") { name.removeLast(); a.permissions = 0o040755 }
            else if raw.hasSuffix("@") { name.removeLast(); a.permissions = 0o120777 }
            else { a.permissions = 0o100644; a.size = 1 }
            return RemoteEntry(name: name, longName: "", attributes: a)
        }
    }
    var listedPaths: [String] { lock.lock(); defer { lock.unlock() }; return listed }
}

final class Collector: @unchecked Sendable {
    var batches: [RemoteSearch.Update] = []
    var paths: [String] { batches.flatMap { $0.hits.map(\.path) } }
}

func search(_ s: FakeServer, _ q: String, limits: RemoteSearch.Limits = .standard, resume: RemoteSearch.State? = nil,
            cancel: RemoteSearch.Cancel = RemoteSearch.Cancel(), clock: @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
            into c: Collector = Collector()) -> (RemoteSearch.Result, Collector) {
    let r = RemoteSearch.run(query: q, in: "/", resume: resume, limits: limits, cancel: cancel, clock: clock, list: { try s.list($0) }) { c.batches.append($0) }
    return (r, c)
}

let basic: [String: [String]] = [
    "/": ["a/", "b/", "report.txt"],
    "/a": ["c/", "report-a.txt"],
    "/b": ["x.txt"],
    "/a/c": ["deep-report.txt"],
]

// Whole walk, breadth first, finds in batches.
do {
    let s = FakeServer(basic)
    let (r, c) = search(s, "report")
    check(r.outcome == .done, "walk ends done")
    check(Set(c.paths) == ["/report.txt", "/a/report-a.txt", "/a/c/deep-report.txt"], "finds all three")
    check(s.listedPaths == ["/", "/a", "/b", "/a/c"], "breadth first, one folder after another: \(s.listedPaths)")
    check(s.maxActive == 1, "one request at a time")
    check(c.batches.count == 4 && c.batches.first?.hits.count == 1, "finds arrive per folder, not at the end")
    check(c.batches.last?.found == 3 && c.batches.last?.folders == 4, "totals in the last update")
    check(!r.canContinue, "nothing to continue after done")
}

// Case and accents.
do {
    let s = FakeServer(["/": ["Příliš.txt", "ŽLUŤOUČKÝ.doc", "plain.txt"]])
    check(Set(search(s, "prilis").1.paths) == ["/Příliš.txt"], "accents ignored: query without them finds the name with them")
    check(Set(search(s, "PŘÍ").1.paths) == ["/Příliš.txt"], "case ignored, accents kept in the query")
    check(Set(search(s, "zlutoucky").1.paths) == ["/ŽLUŤOUČKÝ.doc"], "upper case with accents found by plain lower case")
    check(search(s, "").1.paths.isEmpty, "empty query finds nothing")
    let nfd = FakeServer(["/": ["Cafe\u{301}.txt"]])
    check(search(nfd, "café").1.paths.count == 1, "decomposed name found by composed query")
}

// Depth limit.
do {
    var tree: [String: [String]] = [:]
    var p = ""
    for i in 0..<20 { tree[p.isEmpty ? "/" : p] = ["d\(i)/", "hit\(i).txt"]; p += "/d\(i)" }
    tree[p] = []
    var lim = RemoteSearch.Limits(); lim.depth = 3
    let (r, c) = search(FakeServer(tree), "hit", limits: lim)
    check(r.outcome == .incomplete(.depthLimit), "depth limit reported")
    check(c.paths.count == 4, "folders down to depth 3 searched (\(c.paths.count))")
    check(!r.canContinue, "depth limit leaves nothing to continue")
}

// Depth cut survives a continued run; with skipped folders the result carries both.
do {
    let tree: [String: [String]] = ["/": ["a/", "b/", "f/"], "/a": ["c/"], "/b": ["x"], "/f": []]
    var lim = RemoteSearch.Limits(); lim.depth = 1
    lim.folders = 2
    let s = FakeServer(tree)
    let (r1, _) = search(s, "zz", limits: lim)
    check(r1.outcome == .incomplete(.folderLimit), "first run stops at the folder limit")
    lim.folders = 100
    let (r2, _) = search(s, "zz", limits: lim, resume: r1.state)
    check(r2.outcome == .incomplete(.depthLimit), "continued run is not 'done' after a depth cut: \(r2.outcome)")
    let s2 = FakeServer(tree); s2.failing["/b"] = RemoteError.status(3, "")
    let (r3, _) = search(s2, "zz", limits: lim)
    check(r3.outcome == .incomplete(.skippedAndDepth(1)), "skipped and depth both reported: \(r3.outcome)")
}

// Folder limit and continuation without doubles.
do {
    let s = FakeServer(basic)
    var lim = RemoteSearch.Limits(); lim.folders = 2
    let (r1, c) = search(s, "report", limits: lim)
    check(r1.outcome == .incomplete(.folderLimit) && r1.canContinue, "folder limit, can continue")
    check(r1.state.folders == 2, "two folders counted")
    lim.folders = 1
    let (r2, _) = search(s, "report", limits: lim, resume: r1.state, into: c)
    check(r2.outcome == .incomplete(.folderLimit), "second run stops at its own limit")
    let (r3, _) = search(s, "report", resume: r2.state, into: c)
    check(r3.outcome == .done, "third run finishes")
    check(c.paths.sorted() == ["/a/c/deep-report.txt", "/a/report-a.txt", "/report.txt"], "no find twice, none missing: \(c.paths)")
    check(s.listedPaths.count == 4, "no folder listed twice")
}

// Result limit: stops in the middle of a folder, continuing does not repeat.
do {
    let s = FakeServer(["/": ["h1", "h2", "h3", "h4", "h5", "sub/"], "/sub": ["h6", "h7"]])
    var lim = RemoteSearch.Limits(); lim.results = 3
    let (r1, c) = search(s, "h", limits: lim)
    check(r1.outcome == .incomplete(.resultLimit) && c.paths.count == 3, "result limit stops at 3")
    let (r2, _) = search(s, "h", limits: lim, resume: r1.state, into: c)
    check(r2.outcome == .incomplete(.resultLimit) && c.paths.count == 6, "continuing gives 3 more: \(c.paths.count)")
    let (r3, _) = search(s, "h", limits: lim, resume: r2.state, into: c)
    check(r3.outcome == .done && Set(c.paths).count == c.paths.count && c.paths.count == 7, "all seven once: \(c.paths)")
    check(r3.state.found == 7, "found counted over the runs")
}

// Time limit with a clock the test moves.
do {
    nonisolated(unsafe) var now: TimeInterval = 0
    let s = FakeServer(basic)
    s.onList = { _ in now += 100 }
    let (r, c) = search(s, "report", clock: { now })
    check(r.outcome == .incomplete(.timeLimit), "time limit")
    check(r.canContinue && c.paths.contains("/report.txt"), "found stays, can continue")
}

// Folder that does not answer.
do {
    let s = FakeServer(basic)
    s.slow["/a"] = 1.0
    var lim = RemoteSearch.Limits(); lim.secondsPerFolder = 0.1
    let (r, c) = search(s, "report", limits: lim)
    check(r.outcome == .incomplete(.folderTimeout("/a")), "folder timeout")
    check(c.paths == ["/report.txt"], "finds before it stay")
    check(r.state.pending.first?.path == "/a", "the folder is first in line")
    // Continue: the second timeout skips it and counts it.
    let (r2, c2) = search(s, "report", limits: lim, resume: r.state, into: c)
    check(r2.outcome == .incomplete(.skipped(1)) && r2.state.skippedFolders == ["/a"], "second timeout skips the folder: \(r2.outcome)")
    check(Set(c2.paths) == ["/report.txt"], "the rest was searched (/b has no match)")
    check(r2.state.pending.isEmpty, "nothing left in line")
}

// Cancel while a folder is slow: ends at once, the folder stays in line.
do {
    let s = FakeServer(basic)
    s.slow["/a"] = 3.0
    let cancel = RemoteSearch.Cancel()
    s.onList = { if $0 == "/a" { DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { cancel.cancel() } } }
    let t0 = ProcessInfo.processInfo.systemUptime
    let (r, _) = search(s, "report", cancel: cancel)
    let took = ProcessInfo.processInfo.systemUptime - t0
    check(r.outcome == .cancelled && took < 0.5, "cancel during a slow answer ends fast (\(took) s)")
    check(r.state.pending.first?.path == "/a", "the slow folder stays in line")
}

// Error scope: real FTP and S3 error types.
do {
    typealias S = RemoteSearch
    check(S.scope(of: FTPError.reply(550, "x")) == .folder, "FTP 550 skips the folder")
    check(S.scope(of: FTPError.reply(421, "x")) == .connection, "FTP 421 ends")
    check(S.scope(of: FTPError.reply(530, "x")) == .connection, "FTP 530 ends")
    check(S.scope(of: FTPError.connection("x")) == .connection, "FTP connection error ends")
    check(S.scope(of: S3Error.service(403, "AccessDenied", "")) == .folder, "S3 AccessDenied skips")
    check(S.scope(of: S3Error.service(404, "NoSuchKey", "")) == .folder, "S3 NoSuchKey skips")
    check(S.scope(of: S3Error.service(503, "SlowDown", "")) == .connection, "S3 SlowDown ends")
    check(S.scope(of: S3Error.service(503, "ServiceUnavailable", "")) == .connection, "S3 503 ends")
    check(S.scope(of: S3Error.service(403, "InvalidAccessKeyId", "")) == .connection, "S3 bad key ends")
    check(S.scope(of: S3Error.service(403, "SignatureDoesNotMatch", "")) == .connection, "S3 bad signature ends")
    check(S.scope(of: RemoteError.status(3, "")) == .folder, "SFTP permission skips")
    // Through the walk, so that Continue gets past such a folder.
    let s = FakeServer(basic)
    s.failing["/a"] = FTPError.reply(550, "Permission denied")
    let (r, c) = search(s, "report")
    check(r.outcome == .incomplete(.skipped(1)) && Set(c.paths) == ["/report.txt"], "FTP 550 folder skipped in the walk: \(r.outcome)")
    check(!r.state.pending.contains { $0.path == "/a" }, "skipped folder is not in line again")
    let s2 = FakeServer(basic)
    s2.failing["/a"] = S3Error.service(403, "AccessDenied", "")
    check(search(s2, "report").0.outcome == .incomplete(.skipped(1)), "S3 AccessDenied skipped in the walk")
    let s3 = FakeServer(basic)
    s3.failing["/a"] = FTPError.reply(421, "closing")
    let (r3, _) = search(s3, "report")
    if case .incomplete(.connection) = r3.outcome { check(true, "FTP 421 ends the walk") } else { check(false, "FTP 421 ends the walk") }
}

// The start folder cannot be read: its error, not "skipped 1".
do {
    let s = FakeServer(["/": []]); s.failing["/"] = FTPError.reply(550, "No access")
    let (r, _) = search(s, "x")
    if case .incomplete(.startFolder(let m)) = r.outcome { check(m.contains("No access"), "start folder error returned: \(m)") } else { check(false, "start folder error returned: \(r.outcome)") }
    check(r.canContinue, "start folder stays in line")
}

// Cancel in the middle.
do {
    let cancel = RemoteSearch.Cancel()
    let s = FakeServer(basic)
    s.onList = { if $0 == "/a" { cancel.cancel() } }
    let (r, c) = search(s, "report", cancel: cancel)
    check(r.outcome == .cancelled, "cancelled")
    check(c.paths == ["/report.txt"], "finds so far stay")
    check(s.listedPaths == ["/", "/a"], "nothing listed after cancel")
    s.onList = nil
    let (r2, _) = search(s, "report", resume: r.state, into: c)
    check(r2.outcome == .done && c.paths.count == 3, "continue after cancel finds the rest")
}

// Unreadable folder.
do {
    let s = FakeServer(basic)
    s.failing["/a"] = RemoteError.status(3, "")
    let (r, c) = search(s, "report")
    check(r.outcome == .incomplete(.skipped(1)), "unreadable folder counted: \(r.outcome)")
    check(Set(c.paths) == ["/report.txt"], "the rest searched (/a/c is behind the unreadable folder)")
    check(r.state.skippedFolders == ["/a"], "skipped folder named")
    let s2 = FakeServer(["/": ["gone/", "report"]])
    check(search(s2, "report").0.outcome == .incomplete(.skipped(1)), "vanished folder skipped too")
}

// Symlink loop: the item is found, nothing is entered.
do {
    let s = FakeServer(["/": ["loop@", "real/"], "/real": ["loop@", "loopy.txt"], "/loop": ["never.txt"]])
    let (r, c) = search(s, "loop")
    check(r.outcome == .done, "symlink loop ends")
    check(Set(c.paths) == ["/loop", "/real/loop", "/real/loopy.txt"], "symlinks found as items: \(c.paths)")
    check(!s.listedPaths.contains("/loop"), "symlink not entered")
}

// Lost connection.
do {
    let s = FakeServer(basic)
    s.failing["/b"] = RemoteError.connection("Connection lost")
    let (r, c) = search(s, "report")
    check(r.outcome == .incomplete(.connection("Connection lost")), "connection error ends incomplete")
    check(c.paths.sorted() == ["/a/report-a.txt", "/report.txt"], "finds so far stay: \(c.paths)")
    check(r.canContinue && r.state.pending.first?.path == "/b", "failed folder first in line")
    s.failing["/b"] = nil
    let (r2, _) = search(s, "report", resume: r.state, into: c)
    check(r2.outcome == .done && c.paths.count == 3, "continuing after the connection is back")
    struct Odd: Error {}
    let s3 = FakeServer(basic); s3.failing["/"] = Odd()
    if case .incomplete(.connection) = search(s3, "x").0.outcome { check(true, "any other error counts as connection") } else { check(false, "any other error counts as connection") }
}

// Unsafe names never fall over.
do {
    let s = FakeServer(["/": ["../evil.txt", "ok.txt", "a\0b.txt", "sub/"], "/sub": ["x"]])
    let (r, c) = search(s, "txt")
    check(r.outcome == .done && c.paths == ["/ok.txt"], "unsafe names left out: \(c.paths)")
}

// Start folder and path joining.
do {
    let s = FakeServer(["/data": ["f.txt"]])
    let c = Collector()
    _ = RemoteSearch.run(query: "f", in: "/data", list: { try s.list($0) }) { c.batches.append($0) }
    check(c.paths == ["/data/f.txt"], "start folder")
    check(RemoteSearch.child("/", "a") == "/a" && RemoteSearch.child("/x", "a") == "/x/a", "child paths")
}

if failures > 0 { print("\(failures) FAILED"); exit(1) }
print("all passed")
