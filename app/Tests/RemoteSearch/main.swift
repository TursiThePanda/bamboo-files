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
            else if raw.hasSuffix("~") {   // a link as SFTPClient.list() hands it over: shown as its target folder
                name.removeLast(); a.permissions = 0o120777
                var target = RemoteAttributes(); target.permissions = 0o040755
                return RemoteEntry(name: name, longName: "", attributes: a).showingTarget(target)
            }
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

// A link that list() shows as its target folder is still a link: found, never entered (BAM-110).
do {
    let s = FakeServer(["/": ["up~", "real/"], "/real": ["up~", "deep.txt"], "/up": ["outside.txt"]])
    let (r, c) = search(s, "up")
    check(r.outcome == .done, "shown-as-folder link: search ends")
    check(Set(c.paths) == ["/up", "/real/up"], "shown-as-folder link found as an item: \(c.paths)")
    check(!s.listedPaths.contains("/up") && !s.listedPaths.contains("/real/up"), "shown-as-folder link not entered")
    var target = RemoteAttributes(); target.permissions = 0o040755
    let shown = RemoteEntry(name: "l", longName: "", attributes: RemoteAttributes()).showingTarget(target)
    check(shown.attributes.isDirectory && shown.attributes.isSymlink && !shown.attributes.isRealFolder, "link shown as folder: still a link, not a real folder")
    check(target.isRealFolder, "a plain folder is a real folder")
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

// MARK: Scope and start folder (BAM-94)

do {
    typealias S = RemoteSearch
    check(S.scope(of: FTPError.reply(450, "busy")) == .folder, "FTP 450 belongs to the folder")
    for code in [450, 451, 452, 550, 553, 501, 502] {
        check(S.scope(of: FTPError.reply(code, "x")) == .folder, "FTP \(code) belongs to the folder")
    }
    for code in [421, 425, 426, 331, 332, 530] {
        check(S.scope(of: FTPError.reply(code, "x")) == .connection, "FTP \(code) ends the search")
    }
    check(S.scope(of: FTPError.connection("x")) == .connection, "FTP connection error ends the search")
    // The start folder times out twice: that is the start folder's error, not "skipped 1".
    let s = FakeServer(["/": ["a.txt"]])
    s.slow["/"] = 1.0
    var lim = RemoteSearch.Limits(); lim.secondsPerFolder = 0.1
    let (r, _) = search(s, "a", limits: lim)
    check(r.outcome == .incomplete(.folderTimeout("/")), "start folder: first timeout stops")
    let (r2, _) = search(s, "a", limits: lim, resume: r.state)
    if case .incomplete(.startFolder) = r2.outcome { check(true, "start folder: second timeout is .startFolder") } else { check(false, "start folder: second timeout is .startFolder: \(r2.outcome)") }
    check(r2.state.skippedFolders.isEmpty, "start folder: nothing counted as skipped")
    // A 450 folder below is skipped like a 550 one.
    let s2 = FakeServer(basic); s2.failing["/a"] = FTPError.reply(450, "busy")
    check(search(s2, "report").0.outcome == .incomplete(.skipped(1)), "FTP 450 folder skipped in the walk")
    check(S.coversWholeBucket("/bkt") && S.coversWholeBucket("/bkt/") && !S.coversWholeBucket("/bkt/dir") && !S.coversWholeBucket("/"), "whole bucket is told")
}

// MARK: S3, a listing without a delimiter (BAM-94)

/// A fake S3 that holds `keys` and answers a list with `pageSize` of them and a continuation token.
func s3Paged(_ keys: [String], pageSize: Int, requests: Log, denied: Bool = false) -> Loopback {
    s3Server(requests) { _, target in
        if denied { return (403, "<Error><Code>AccessDenied</Code><Message>no</Message></Error>") }
        let items = URLComponents(string: "http://h" + target)?.queryItems ?? []
        func q(_ n: String) -> String? { items.first { $0.name == n }?.value }
        let all = keys.filter { $0.hasPrefix(q("prefix") ?? "") }
        let start = q("continuation-token").flatMap { Int($0.dropFirst()) } ?? 0
        let slice = all[min(start, all.count)..<min(start + pageSize, all.count)]
        let more = start + pageSize < all.count
        let contents = slice.map { "<Contents><Key>\($0)</Key><Size>5</Size></Contents>" }.joined()
        let next = more ? "<NextContinuationToken>t\(start + pageSize)</NextContinuationToken>" : ""
        return (200, "<?xml version=\"1.0\"?><ListBucketResult><IsTruncated>\(more)</IsTruncated>\(next)\(contents)</ListBucketResult>")
    }
}

func flatSearch(_ client: S3Client, _ path: String, _ q: String, limits: RemoteSearch.Limits = .standard,
                resume: RemoteSearch.State? = nil, into c: Collector = Collector()) -> (RemoteSearch.Result, Collector) {
    let r = RemoteSearch.runFlat(query: q, in: path, resume: resume, limits: limits, page: { try client.listFlat(path, token: $0) }) { c.batches.append($0) }
    return (r, c)
}

let photoKeys = ["fotky/2024/a.jpg", "fotky/2024/b.jpg", "fotky/2023/c.jpg", "docs/2024-plan.txt", "dir//x2024", "dir/x2024", "other/readme.md"]

do {
    let log = Log()
    let server = s3Paged(photoKeys, pageSize: 3, requests: log)
    let (r, c) = flatSearch(s3Client(server), "/bkt", "2024")
    check(r.outcome == .done && !r.canContinue, "S3 flat: ends done: \(r.outcome)")
    check(Set(c.paths) == ["/bkt/fotky/2024", "/bkt/docs/2024-plan.txt", "/bkt/dir/x2024"], "S3 flat: a folder from the middle of a key, files by name: \(c.paths)")
    check(c.paths.filter { $0 == "/bkt/fotky/2024" }.count == 1, "S3 flat: the folder holding two keys is found once")
    check(!c.paths.contains { $0.contains("//") }, "S3 flat: the \"dir//x2024\" key is left out")
    let folder = c.batches.flatMap(\.hits).first { $0.path == "/bkt/fotky/2024" }
    check(folder?.entry.attributes.isDirectory == true && folder?.entry.name == "2024", "S3 flat: the folder hit is a folder entry named by its last part")
    let file = c.batches.flatMap(\.hits).first { $0.path == "/bkt/dir/x2024" }
    check(file?.entry.attributes.isDirectory == false && file?.entry.attributes.size == 5, "S3 flat: the file hit is a file with its size")
    let gets = log.all.filter { $0.hasPrefix("GET") }
    check(gets.count == 3 && c.batches.count == 3 && c.batches.last?.folders == 3, "S3 flat: 7 keys on pages of 3 are 3 requests and 3 updates: \(gets.count)")
    check(!gets.contains { $0.contains("delimiter") }, "S3 flat: no delimiter in any request")
    check(gets.dropFirst().allSatisfy { $0.contains("continuation-token=") } && !gets[0].contains("continuation-token"), "S3 flat: the later pages carry the token")
}

// A folder below the bucket: keys are relative to its prefix, paths are joined to it.
do {
    let log = Log()
    let server = s3Paged(photoKeys, pageSize: 100, requests: log)
    let (r, c) = flatSearch(s3Client(server), "/bkt/fotky", "2023")
    check(r.outcome == .done && c.paths == ["/bkt/fotky/2023"], "S3 flat: below a folder: \(c.paths)")
    check(log.all.first?.contains("prefix=fotky%2F") == true, "S3 flat: the prefix is the open folder")
    // A match in the folder's own name above the prefix is not a find.
    check(flatSearch(s3Client(server), "/bkt/fotky", "fotky").1.paths.isEmpty, "S3 flat: the open folder's own name does not match")
}

// A folder marker key is a folder, not a file.
do {
    let server = s3Paged(["photos/", "photos/2024/", "photos/2024/a.jpg"], pageSize: 100, requests: Log())
    let c = flatSearch(s3Client(server), "/bkt", "2024").1
    check(c.paths == ["/bkt/photos/2024"] && c.batches.flatMap(\.hits).first?.entry.attributes.isDirectory == true, "S3 flat: a marker \"photos/2024/\" and a file below it give one folder: \(c.paths)")
}

// The page limit, then Continue: no page twice, no find twice.
do {
    let log = Log()
    let server = s3Paged(photoKeys, pageSize: 3, requests: log)
    var lim = RemoteSearch.Limits(); lim.pages = 1
    let client = s3Client(server)
    let (r, c) = flatSearch(client, "/bkt", "2024", limits: lim)
    check(r.outcome == .incomplete(.pageLimit) && r.canContinue, "S3 flat: the page limit stops, Continue makes sense: \(r.outcome)")
    check(c.paths == ["/bkt/fotky/2024"], "S3 flat: what the first page held is reported: \(c.paths)")
    let (r2, _) = flatSearch(client, "/bkt", "2024", limits: lim, resume: r.state, into: c)
    check(r2.outcome == .incomplete(.pageLimit), "S3 flat: a continued run has its own page limit")
    let (r3, _) = flatSearch(client, "/bkt", "2024", resume: r2.state, into: c)
    check(r3.outcome == .done, "S3 flat: and ends done")
    check(Set(c.paths).count == c.paths.count && Set(c.paths) == ["/bkt/fotky/2024", "/bkt/docs/2024-plan.txt", "/bkt/dir/x2024"], "S3 flat: all found once over the three runs: \(c.paths)")
    let gets = log.all.filter { $0.hasPrefix("GET") }
    check(gets.count == 3 && Set(gets).count == 3, "S3 flat: three pages asked once each")
}

// The result limit in the middle of a page: the page is asked again, nothing is reported twice.
do {
    let server = s3Paged(["a/x1", "a/x2", "a/x3", "a/x4", "a/x5"], pageSize: 10, requests: Log())
    var lim = RemoteSearch.Limits(); lim.results = 2
    let client = s3Client(server)
    let (r, c) = flatSearch(client, "/bkt", "x", limits: lim)
    check(r.outcome == .incomplete(.resultLimit) && c.paths.count == 2 && r.canContinue, "S3 flat: result limit stops with 2: \(r.outcome)")
    let (r2, _) = flatSearch(client, "/bkt", "x", limits: lim, resume: r.state, into: c)
    check(r2.outcome == .incomplete(.resultLimit) && Set(c.paths).count == 4 && c.paths.count == 4, "S3 flat: Continue goes on without a repeat: \(c.paths)")
    let (r3, _) = flatSearch(client, "/bkt", "x", resume: r2.state, into: c)
    check(r3.outcome == .done && c.paths.count == 5 && Set(c.paths).count == 5, "S3 flat: and ends done")
}

// Errors: the first page is the folder itself.
do {
    let denied = s3Paged([], pageSize: 1, requests: Log(), denied: true)
    let (r, _) = flatSearch(s3Client(denied), "/bkt/secret", "x")
    if case .incomplete(.startFolder) = r.outcome { check(true, "S3 flat: AccessDenied on the first page is .startFolder") } else { check(false, "S3 flat: AccessDenied on the first page is .startFolder: \(r.outcome)") }
    let none = s3Paged(["a/b"], pageSize: 1, requests: Log())
    let (r2, _) = flatSearch(s3Client(none), "/bkt/missing", "x")
    if case .incomplete(.startFolder) = r2.outcome { check(true, "S3 flat: a folder that does not exist is .startFolder") } else { check(false, "S3 flat: a folder that does not exist is .startFolder: \(r2.outcome)") }
}

// IsTruncated without a token, or with the token that was asked with, is incomplete, not done.
do {
    let noToken = s3Server(Log()) { _, _ in
        (200, "<ListBucketResult><IsTruncated>true</IsTruncated><Contents><Key>a/x1</Key><Size>5</Size></Contents></ListBucketResult>")
    }
    let (r, c) = flatSearch(s3Client(noToken), "/bkt", "x")
    if case .incomplete(.connection(let why)) = r.outcome { check(!why.isEmpty && c.paths == ["/bkt/a/x1"], "S3 flat: truncated without a token is incomplete with a reason, the page is reported") }
    else { check(false, "S3 flat: truncated without a token is incomplete: \(r.outcome)") }
    check(r.canContinue, "S3 flat: and can be continued")
    let same = s3Server(Log()) { _, _ in
        (200, "<ListBucketResult><IsTruncated>true</IsTruncated><NextContinuationToken>t</NextContinuationToken><Contents><Key>a/x1</Key><Size>5</Size></Contents></ListBucketResult>")
    }
    let (r2, _) = flatSearch(s3Client(same), "/bkt", "x")
    if case .incomplete(.connection) = r2.outcome { check(true, "S3 flat: the same token again is incomplete") }
    else { check(false, "S3 flat: the same token again is incomplete: \(r2.outcome)") }
}

// A page that does not answer; a cancel.
do {
    nonisolated(unsafe) var calls = 0
    var lim = RemoteSearch.Limits(); lim.secondsPerFolder = 0.1
    let slow: @Sendable (String?) throws -> RemoteSearch.FlatPage = { _ in Thread.sleep(forTimeInterval: 1); return RemoteSearch.FlatPage(objects: [], next: nil) }
    let r = RemoteSearch.runFlat(query: "x", in: "/bkt", limits: lim, page: slow) { _ in calls += 1 }
    check(r.outcome == .incomplete(.folderTimeout("/bkt")) && r.canContinue, "S3 flat: a page that does not answer stops the search")
    let r2 = RemoteSearch.runFlat(query: "x", in: "/bkt", resume: r.state, limits: lim, page: slow) { _ in }
    if case .incomplete(.startFolder) = r2.outcome { check(true, "S3 flat: the second time on the first page is .startFolder") } else { check(false, "S3 flat: the second time on the first page is .startFolder: \(r2.outcome)") }
    let cancel = RemoteSearch.Cancel()
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { cancel.cancel() }
    let t0 = ProcessInfo.processInfo.systemUptime
    let r3 = RemoteSearch.runFlat(query: "x", in: "/bkt", cancel: cancel, page: slow) { _ in }
    check(r3.outcome == .cancelled && r3.canContinue && ProcessInfo.processInfo.systemUptime - t0 < 0.8, "S3 flat: cancel ends a waiting page at once")
}

// MARK: FTP, a connection of its own for the search (BAM-94)

/// A fake FTP server with MLSD over a passive data connection. `tree`: folder -> names, "/" at the end
/// of a name for a folder. `hang`: MLSD of these never answers. `busy`: answered 450. From the
/// connection number `refuseFrom` on the greeting is 421. Every event is logged with the number
/// of its connection: "1 MLSD /", "2 closed".
final class FTPFake: @unchecked Sendable {
    let tree: [String: [String]]
    var hang: Set<String> = []
    var busy: Set<String> = []
    var refuseFrom = Int.max
    /// From this connection number on the server accepts and says nothing.
    var silentFrom = Int.max
    /// MLSD of these closes the connection, the first time only.
    var dropOnce: Set<String> = []
    /// MLSD of these is answered with this reply line, once, and the connection is closed.
    var replyOnce: [String: String] = [:]
    let events = Log()
    private let lock = NSLock()
    private var count = 0
    private var dataServers: [Loopback] = []
    var server: Loopback!

    init(_ tree: [String: [String]]) {
        self.tree = tree
        server = Loopback { [unowned self] fd in self.serve(fd) }
    }

    var connections: Int { lock.withLock { count } }
    func events(of id: Int) -> [String] { events.all.filter { $0.hasPrefix("\(id) ") } }

    private final class Box: @unchecked Sendable {
        let ready = DispatchSemaphore(value: 0)
        var payload = ""
    }

    private func serve(_ fd: Int32) {
        let id = lock.withLock { count += 1; return count }
        events.add("\(id) open")
        defer { events.add("\(id) closed") }
        if id >= refuseFrom { writeAll(fd, "421 Too many connections\r\n"); return }
        if id >= silentFrom { while readLine(fd) != nil {}; return }
        writeAll(fd, "220 fake\r\n")
        var box = Box()
        while let line = readLine(fd) {
            let verb = line.split(separator: " ").first.map { $0.uppercased() } ?? ""
            let arg = line.count > verb.count ? String(line.dropFirst(verb.count + 1)) : ""
            if verb == "MLSD" { events.add("\(id) MLSD \(arg)") }
            switch verb {
            case "USER": writeAll(fd, "331 password please\r\n")
            case "PASS": writeAll(fd, "230 in\r\n")
            case "FEAT": writeAll(fd, "211-Features:\r\n MLST type*;size*;modify*;\r\n UTF8\r\n211 End\r\n")
            case "OPTS", "TYPE", "NOOP": writeAll(fd, "200 ok\r\n")
            case "EPSV":
                let mine = Box()
                box = mine
                let data = Loopback { dfd in
                    _ = mine.ready.wait(timeout: .now() + 5)
                    writeAll(dfd, mine.payload)
                }
                lock.withLock { dataServers.append(data) }
                writeAll(fd, "229 Entering Extended Passive Mode (|||\(data.port)|)\r\n")
            case "MLSD":
                if hang.contains(arg) { while readLine(fd) != nil {}; return }
                if lock.withLock({ dropOnce.remove(arg) != nil }) { return }
                if let reply = lock.withLock({ replyOnce.removeValue(forKey: arg) }) { box.ready.signal(); writeAll(fd, reply + "\r\n"); return }
                if busy.contains(arg) { box.ready.signal(); writeAll(fd, "450 busy\r\n"); continue }
                guard let names = tree[arg] else { box.ready.signal(); writeAll(fd, "550 no such folder\r\n"); continue }
                box.payload = names.map { n in
                    n.hasSuffix("/") ? "type=dir;modify=20261205101500; \(n.dropLast())\r\n" : "type=file;size=12;modify=20261205101500; \(n)\r\n"
                }.joined()
                writeAll(fd, "150 here it comes\r\n")
                box.ready.signal()
                // The data connection is closed by its own thread when the payload is out.
                usleep(50_000)
                writeAll(fd, "226 done\r\n")
            case "QUIT": writeAll(fd, "221 bye\r\n"); return
            default: writeAll(fd, "502 not here\r\n")
            }
        }
    }

    func client() throws -> FTPClient {
        let target = RemoteTarget(URL(string: "ftp://u@127.0.0.1:\(server.port)/")!)!
        return try FTPClient(target: target, config: FTPConfig(), password: "p")
    }
}

func ftpSearch(_ search: FTPSearchConnection, _ q: String, limits: RemoteSearch.Limits = .standard, resume: RemoteSearch.State? = nil,
               cancel: RemoteSearch.Cancel = RemoteSearch.Cancel(), into c: Collector = Collector()) -> (RemoteSearch.Result, Collector) {
    let r = RemoteSearch.run(query: q, in: "/", resume: resume, limits: limits, cancel: cancel, abandon: { search.abandon() }, list: { try search.list($0) }) { c.batches.append($0) }
    return (r, c)
}

func waitUntil(_ seconds: TimeInterval, _ condition: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end { if condition() { return true }; usleep(20_000) }
    return condition()
}

let ftpTree: [String: [String]] = ["/": ["a/", "b/", "report.txt"], "/a": ["report-a.txt"], "/b": ["x.txt"]]

// The search runs on a second connection, which is closed at the end.
do {
    let fake = FTPFake(ftpTree)
    let main = try fake.client()
    let search = FTPSearchConnection(owner: main)
    let (r, c) = ftpSearch(search, "report")
    check(r.outcome == .done && Set(c.paths) == ["/report.txt", "/a/report-a.txt"], "FTP search: finds over MLSD: \(c.paths) \(r.outcome)")
    check(fake.connections == 2, "FTP search: a second connection was opened: \(fake.connections)")
    check(fake.events(of: 1).allSatisfy { !$0.contains("MLSD") }, "FTP search: the shared connection listed nothing")
    check(fake.events(of: 2).filter { $0.contains("MLSD") }.count == 3, "FTP search: all three folders on the second one")
    search.close()
    check(waitUntil(2) { fake.events(of: 2).contains("2 closed") }, "FTP search: the second connection is closed after the search")
    check((try? main.list("/").count) == 3, "FTP search: the shared connection still works")
    main.close()
}

// A folder that never answers: the search connection is aborted at once, the shared one is not held up,
// and Continue uses a new connection.
do {
    let fake = FTPFake(ftpTree)
    fake.hang = ["/a"]
    let main = try fake.client()
    let search = FTPSearchConnection(owner: main)
    var lim = RemoteSearch.Limits(); lim.secondsPerFolder = 2   // the connection is made inside this time: a busy Mac needs more than a fraction of a second
    let (r, c) = ftpSearch(search, "report", limits: lim)
    check(r.outcome == .incomplete(.folderTimeout("/a")) && r.canContinue, "FTP timeout: the hanging folder stops the search: \(r.outcome)")
    check(waitUntil(2) { fake.events(of: 2).contains("2 closed") }, "FTP timeout: the connection of the hanging query is closed at once")
    let t0 = Date()
    check((try? main.list("/").count) == 3 && Date().timeIntervalSince(t0) < 1, "FTP timeout: the shared connection is not held up")
    fake.hang = []
    let (r2, _) = ftpSearch(search, "report", limits: lim, resume: r.state, into: c)
    check(r2.outcome == .done && Set(c.paths) == ["/report.txt", "/a/report-a.txt"], "FTP timeout: Continue finishes: \(r2.outcome) \(c.paths)")
    check(fake.connections == 3 && fake.events(of: 3).contains { $0.contains("MLSD /a") }, "FTP timeout: Continue used a new connection (\(fake.connections))")
    search.close()
    check(waitUntil(2) { fake.events(of: 3).contains("3 closed") }, "FTP timeout: and it is closed at the end")
    main.close()
}

// After a folder is given up on (second timeout), the next one is really asked, not skipped.
do {
    let fake = FTPFake(ftpTree)
    fake.hang = ["/a"]
    let main = try fake.client()
    let search = FTPSearchConnection(owner: main)
    var lim = RemoteSearch.Limits(); lim.secondsPerFolder = 2   // the connection is made inside this time: a busy Mac needs more than a fraction of a second
    let (r, c) = ftpSearch(search, "x.t", limits: lim)
    let (r2, _) = ftpSearch(search, "x.t", limits: lim, resume: r.state, into: c)
    check(r2.outcome == .incomplete(.skipped(1)) && r2.state.skippedFolders == ["/a"] && c.paths == ["/b/x.txt"],
          "FTP timeout: the next folder is listed after one was given up: \(r2.outcome) \(c.paths)")
    check(fake.events(of: fake.connections).contains { $0.contains("MLSD /b") }, "FTP timeout: the server was asked for /b")
    search.close(); main.close()
}

// Cancel during a hanging query closes the connection too.
do {
    let fake = FTPFake(ftpTree)
    fake.hang = ["/b"]
    let main = try fake.client()
    let search = FTPSearchConnection(owner: main)
    let cancel = RemoteSearch.Cancel()
    // Cancel once the server has the query that never answers (a busy Mac may take long to connect).
    DispatchQueue.global().async { _ = waitUntil(10) { fake.events(of: 2).contains { $0.contains("MLSD /b") } }; usleep(100_000); cancel.cancel() }
    let t0 = Date()
    let (r, _) = ftpSearch(search, "report", cancel: cancel)
    check(r.outcome == .cancelled && r.canContinue && Date().timeIntervalSince(t0) < 1.5, "FTP cancel: ends at once: \(r.outcome)")
    check(waitUntil(2) { fake.events(of: 2).contains("2 closed") }, "FTP cancel: the connection of the hanging query is closed")
    check((try? main.list("/").count) == 3, "FTP cancel: the shared connection works")
    main.close()
}

// A folder the server answers 450 to is skipped; the search connection stays.
do {
    let fake = FTPFake(ftpTree)
    fake.busy = ["/a"]
    let main = try fake.client()
    let search = FTPSearchConnection(owner: main)
    let (r, c) = ftpSearch(search, "x.t")
    check(r.outcome == .incomplete(.skipped(1)) && c.paths == ["/b/x.txt"], "FTP 450: the folder is skipped, the walk goes on: \(r.outcome) \(c.paths)")
    check(fake.connections == 2, "FTP 450: no new connection for it")
    search.close(); main.close()
}

// 421 on the second connection: the caller is asked, nothing was listed.
do {
    let fake = FTPFake(ftpTree)
    fake.refuseFrom = 2
    let main = try fake.client()
    let search = FTPSearchConnection(owner: main)
    let (r, c) = ftpSearch(search, "report")
    if case .incomplete(.needsSharedConnection(let text)) = r.outcome { check(text.contains("Too many"), "FTP 421: the state asks for the shared connection, with the server's text") }
    else { check(false, "FTP 421: the state asks for the shared connection: \(r.outcome)") }
    check(c.paths.isEmpty && r.canContinue, "FTP 421: nothing found yet, Continue possible")
    // The caller said yes: the same State runs on the shared connection.
    let c2 = Collector()
    let r2 = RemoteSearch.run(query: "report", in: "/", resume: r.state, list: { try main.list($0) }) { c2.batches.append($0) }
    check(r2.outcome == .done && Set(c2.paths) == ["/report.txt", "/a/report-a.txt"], "FTP 421: the shared connection finishes the same search: \(c2.paths)")
    search.close(); main.close()
}

// A server that accepts the second connection and says nothing: Cancel does not wait for the connecting.
do {
    let fake = FTPFake(ftpTree)
    fake.silentFrom = 2
    let main = try fake.client()
    let search = FTPSearchConnection(owner: main)
    let cancel = RemoteSearch.Cancel()
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { cancel.cancel() }
    let t0 = Date()
    let (r, _) = ftpSearch(search, "report", cancel: cancel)
    check(r.outcome == .cancelled && Date().timeIntervalSince(t0) < 1.5, "FTP silent: cancel ends the search: \(r.outcome)")
    let t1 = Date()
    search.abandon(); search.close()
    check(Date().timeIntervalSince(t1) < 0.5, "FTP silent: abandon and close do not wait for the connecting")
    check((try? main.list("/").count) == 3, "FTP silent: the shared connection works")
    main.close()
}

// The server closes the connection in the middle of the search: Continue opens a new one.
do {
    let fake = FTPFake(ftpTree)
    fake.dropOnce = ["/a"]
    let main = try fake.client()
    let search = FTPSearchConnection(owner: main)
    let (r, c) = ftpSearch(search, "report")
    if case .incomplete(.connection) = r.outcome { check(r.canContinue, "FTP drop: the search is incomplete and can go on") }
    else { check(false, "FTP drop: the lost connection is reported: \(r.outcome)") }
    let (r2, _) = ftpSearch(search, "report", resume: r.state, into: c)
    check(r2.outcome == .done && Set(c.paths) == ["/report.txt", "/a/report-a.txt"], "FTP drop: Continue finishes: \(r2.outcome) \(c.paths)")
    check(fake.connections == 3, "FTP drop: Continue used a new connection (\(fake.connections))")
    search.close(); main.close()
}

// The server says it is closing the connection (421, 425, 426) without the socket being lost yet:
// the connection is dropped all the same, so the first "Continue" does not fail on a dead one.
for code in [421, 425, 426] {
    let fake = FTPFake(ftpTree)
    fake.replyOnce = ["/a": "\(code) closing"]
    let main = try fake.client()
    let search = FTPSearchConnection(owner: main)
    let (r, c) = ftpSearch(search, "report")
    if case .incomplete(.connection) = r.outcome { check(r.canContinue, "FTP \(code): the search is incomplete and can go on") }
    else { check(false, "FTP \(code): the search is incomplete: \(r.outcome)") }
    let (r2, _) = ftpSearch(search, "report", resume: r.state, into: c)
    check(r2.outcome == .done && Set(c.paths) == ["/report.txt", "/a/report-a.txt"], "FTP \(code): the first Continue finishes: \(r2.outcome) \(c.paths)")
    check(fake.connections == 3, "FTP \(code): Continue used a new connection (\(fake.connections))")
    search.close(); main.close()
}

if failures > 0 { print("\(failures) FAILED"); exit(1) }
// Dates that do not fit into a server's 32 bits ended the app (#111).
for line in ["type=file;modify=16010101000000; old", "type=file;modify=21070101000000; far"] {
    let entry = FTPListing.machine(line)
    check(entry != nil && entry?.attributes.modifyTime == nil, "a date out of range is no date: \(line)")
}
check(FTPListing.unix("-rw-r--r--   1 u g 12 Dec 31  1969 zero")?.attributes.modifyTime == nil, "31 December 1969 in ls -l is no date")
check(FTPListing.machine("type=file;modify=20261205101500; new")?.attributes.modifyTime == 1_796_465_700, "an ordinary date is kept")

print("all passed")
