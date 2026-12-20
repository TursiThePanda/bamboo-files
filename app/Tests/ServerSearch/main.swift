import Foundation

// Run with scripts/test.sh. The model of a search on a server (ServerSearch): finds arrive while it
// runs, a replaced, reset or closed search is cancelled and its late answers are dropped, an
// incomplete search says why and offers Continue only where it makes sense, FTP 421 asks first.

nonisolated(unsafe) var failures = 0   // the tests run on the main thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

/// Folder path -> names inside; a name ending in "/" is a folder. A folder in `held` waits for `gate`.
final class FakeServer: @unchecked Sendable {
    let tree: [String: [String]]
    var held: Set<String> = []
    var failing: [String: Error] = [:]
    let gate = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var abandoned = 0

    init(_ tree: [String: [String]]) { self.tree = tree }

    func list(_ path: String) throws -> [RemoteEntry] {
        if held.contains(path) { _ = gate.wait(timeout: .now() + 10) }
        if let e = failing[path] { throw e }
        guard let names = tree[path] else { throw RemoteError.status(2, "No such file") }
        return names.map { raw in
            var a = RemoteAttributes()
            var name = raw
            if raw.hasSuffix("/") { name.removeLast(); a.permissions = 0o040755 } else { a.permissions = 0o100644; a.size = 1 }
            return RemoteEntry(name: name, longName: "", attributes: a)
        }
    }
    func release() { gate.signal() }
    func noteAbandoned() { lock.withLock { abandoned += 1 } }
    var abandonedCount: Int { lock.withLock { abandoned } }
}

final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [RemoteSearch.Cancel] = []
    private var shared: [Bool] = []
    func add(_ c: RemoteSearch.Cancel) { lock.withLock { all.append(c) } }
    func addShared(_ s: Bool) { lock.withLock { shared.append(s) } }
    var cancels: [RemoteSearch.Cancel] { lock.withLock { all } }
    var sharedFlags: [Bool] { lock.withLock { shared } }
}

func runner(_ server: FakeServer, _ seen: Seen = Seen(), limits: RemoteSearch.Limits = .standard) -> ServerSearch.Runner {
    { query, resume, cancel, update in
        seen.add(cancel)
        return RemoteSearch.run(query: query, in: "/", resume: resume, limits: limits, cancel: cancel,
                                abandon: { server.noteAbandoned() }, list: { try server.list($0) }, update: update)
    }
}

@MainActor func pump(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

@MainActor func waitFor(_ what: String = "", seconds: Double = 5, _ done: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while !done(), Date() < end { pump(0.02) }
    return done()
}

@MainActor func finished(_ s: ServerSearch) -> Bool { s.result != nil }


let basic: [String: [String]] = [
    "/": ["a/", "b/", "report.txt"],
    "/a": ["report-a.txt", "c/"],
    "/b": ["x.txt"],
    "/a/c": ["deep-report.txt"],
]
@MainActor func paths(_ s: ServerSearch) -> Set<String> { Set(s.hits.map(\.path)) }
let all: Set<String> = ["/report.txt", "/a/report-a.txt", "/a/c/deep-report.txt"]
let noConfirm: @MainActor (String) -> Bool = { _ in false }

// A search runs, the finds arrive, it ends done.
do {
    let s = ServerSearch()
    s.start(query: "report", countsPages: false, make: { _ in runner(FakeServer(basic)) }, confirmShared: noConfirm)
    check(s.isRunning, "a started search is running")
    check(waitFor { finished(s) }, "the search ends")
    check(paths(s) == all, "all finds arrived: \(paths(s))")
    if case .done? = s.result?.outcome { check(!s.canContinue, "done: no Continue") } else { check(false, "done: \(String(describing: s.result?.outcome))") }
    check(s.statusText.contains("3"), "the status line has the number of finds: \(s.statusText)")
}

// A new search while one runs: the old one is cancelled and its late answers are dropped.
do {
    let seen = Seen()
    let slow = FakeServer(basic)
    slow.held = ["/"]
    let s = ServerSearch()
    s.start(query: "x", countsPages: false, make: { _ in runner(slow, seen) }, confirmShared: noConfirm)
    pump(0.2)
    s.start(query: "report", countsPages: false, make: { _ in runner(FakeServer(basic), seen) }, confirmShared: noConfirm)
    check(waitFor { finished(s) }, "the second search ends")
    check(seen.cancels.count == 2 && seen.cancels[0].isCancelled, "the first search was told to cancel")
    check(waitFor { slow.abandonedCount == 1 }, "the first search gave up its connection (abandon)")
    slow.release()
    pump(0.3)
    check(paths(s) == all, "late answers of the first search are not in the finds: \(paths(s))")
    check(s.query == "report", "the query is the second one")
}

// Leaving the folder or closing the tab (reset): cancelled, nothing comes back.
do {
    let seen = Seen()
    let slow = FakeServer(basic)
    slow.held = ["/a"]
    let s = ServerSearch()
    s.start(query: "report", countsPages: false, make: { _ in runner(slow, seen) }, confirmShared: noConfirm)
    check(waitFor { s.hits.count == 1 }, "the find of the first folder arrives while the search runs")
    s.reset()
    check(seen.cancels[0].isCancelled, "reset cancels the search")
    check(waitFor { slow.abandonedCount == 1 }, "reset closes the connection (abandon)")
    slow.release()
    pump(0.3)
    if case .idle = s.phase { check(true, "after reset the model is idle") } else { check(false, "after reset the model is idle") }
    check(s.hits.isEmpty && s.found == 0, "after reset the finds are gone and none come late")
}

// The model is dropped (tab closed): the search is told to cancel.
do {
    let seen = Seen()
    let slow = FakeServer(basic)
    slow.held = ["/"]
    var s: ServerSearch? = ServerSearch()
    s?.start(query: "report", countsPages: false, make: { _ in runner(slow, seen) }, confirmShared: noConfirm)
    pump(0.2)
    s = nil
    check(seen.cancels.first?.isCancelled == true, "a model that is gone cancels its search")
    check(waitFor { slow.abandonedCount == 1 }, "and closes its connection")
    slow.release()
}

// Cancel keeps what was found; Continue goes on without reporting a find twice.
do {
    let slow = FakeServer(basic)
    slow.held = ["/a"]
    let s = ServerSearch()
    let make: (Bool) -> ServerSearch.Runner = { _ in runner(slow) }
    s.start(query: "report", countsPages: false, make: make, confirmShared: noConfirm)
    check(waitFor { s.hits.count == 1 }, "cancel: the first find is there")
    s.cancel()
    if case .cancelling = s.phase { check(true, "cancel: the state says it is cancelling") } else { check(false, "cancel: cancelling") }
    check(waitFor { finished(s) }, "cancel: the search ends")
    if case .cancelled? = s.result?.outcome { check(true, "cancel: outcome cancelled") } else { check(false, "cancel: outcome") }
    check(paths(s) == ["/report.txt"], "cancel: what was found stays: \(paths(s))")
    check(s.canContinue, "cancel: Continue is offered")
    check(s.statusText.hasPrefix("Cancelled"), "cancel: the status line says so: \(s.statusText)")
    slow.release()
    slow.held = []
    s.continueSearch()
    check(waitFor { finished(s) }, "continue: the search ends")
    check(paths(s) == all && s.hits.count == 3, "continue: all finds, none twice: \(s.hits.map(\.path))")
    if case .done? = s.result?.outcome { check(!s.canContinue, "continue: done, no Continue") } else { check(false, "continue: done") }
}

// A limit: incomplete, the reason in words, Continue.
do {
    var limits = RemoteSearch.Limits.standard
    limits.results = 1
    let s = ServerSearch()
    s.start(query: "report", countsPages: false, make: { _ in runner(FakeServer(basic), limits: limits) }, confirmShared: noConfirm)
    check(waitFor { finished(s) }, "limit: the search ends")
    if case .incomplete(.resultLimit)? = s.result?.outcome { check(s.canContinue, "limit: Continue is offered") } else { check(false, "limit: \(String(describing: s.result?.outcome))") }
    check(s.statusText.hasPrefix("Incomplete") && s.statusText.contains("1"), "limit: the status line gives the reason: \(s.statusText)")
}

// A start folder that cannot be read: the reason, no Continue (nothing was searched, retrying is a new search).
do {
    let server = FakeServer(basic)
    server.failing["/"] = RemoteError.status(3, "")
    let s = ServerSearch()
    s.start(query: "report", countsPages: false, make: { _ in runner(server) }, confirmShared: noConfirm)
    check(waitFor { finished(s) }, "start folder: the search ends")
    if case .incomplete(.startFolder)? = s.result?.outcome { check(!s.canContinue, "start folder: no Continue") } else { check(false, "start folder: \(String(describing: s.result?.outcome))") }
    check(s.hits.isEmpty, "start folder: nothing found")
}

// A lost connection in the middle: the finds stay, Continue.
do {
    let server = FakeServer(basic)
    server.failing["/a"] = RemoteError.connection("Connection lost")
    let s = ServerSearch()
    s.start(query: "report", countsPages: false, make: { _ in runner(server) }, confirmShared: noConfirm)
    check(waitFor { finished(s) }, "connection: the search ends")
    if case .incomplete(.connection)? = s.result?.outcome { check(s.canContinue, "connection: Continue is offered") } else { check(false, "connection: \(String(describing: s.result?.outcome))") }
    check(paths(s) == ["/report.txt"], "connection: the finds stay")
    check(s.statusText.contains("Connection lost"), "connection: the reason is in the status line: \(s.statusText)")
}

// Unreadable folders and the depth limit: both are said, nothing is "done".
do {
    var limits = RemoteSearch.Limits.standard
    limits.depth = 1
    let server = FakeServer(basic)
    server.failing["/b"] = RemoteError.status(3, "")
    let s = ServerSearch()
    s.start(query: "report", countsPages: false, make: { _ in runner(server, limits: limits) }, confirmShared: noConfirm)
    check(waitFor { finished(s) }, "skipped and depth: the search ends")
    if case .incomplete(.skippedAndDepth(1))? = s.result?.outcome {
        check(!s.canContinue, "skipped and depth: nothing left to continue")
        check(s.statusText.contains("1"), "skipped and depth: the status line says what was left out: \(s.statusText)")
    } else { check(false, "skipped and depth: \(String(describing: s.result?.outcome))") }
    check(paths(s) == ["/report.txt", "/a/report-a.txt"], "skipped and depth: finds above the limit: \(paths(s))")
}

// FTP 421: the user is asked; yes goes on over the shared connection, no leaves it incomplete.
do {
    let server = FakeServer(basic)
    let seen = Seen()
    let make: (Bool) -> ServerSearch.Runner = { shared in
        seen.addShared(shared)
        if shared { return runner(server) }
        return { _, resume, _, _ in
            RemoteSearch.run(query: "report", in: "/", resume: resume, list: { _ in throw RemoteSearch.ConnectionRefused(message: "Too many connections") }, update: { _ in })
        }
    }
    nonisolated(unsafe) var asked: [String] = []
    let s = ServerSearch()
    s.start(query: "report", countsPages: false, make: make, confirmShared: { asked.append($0); return true })
    check(waitFor { finished(s) }, "421 yes: the search ends")
    check(asked == ["Too many connections"], "421 yes: the user was asked once, with the server's words: \(asked)")
    check(seen.sharedFlags == [false, true], "421 yes: the second run used the shared connection: \(seen.sharedFlags)")
    if case .done? = s.result?.outcome { check(paths(s) == all, "421 yes: finds: \(paths(s))") } else { check(false, "421 yes: \(String(describing: s.result?.outcome))") }

    asked = []
    let t = ServerSearch()
    t.start(query: "report", countsPages: false, make: make, confirmShared: { asked.append($0); return false })
    check(waitFor { finished(t) }, "421 no: the search ends")
    if case .incomplete(.needsSharedConnection)? = t.result?.outcome { check(t.canContinue, "421 no: incomplete, Continue asks again") } else { check(false, "421 no: \(String(describing: t.result?.outcome))") }
    t.continueSearch()
    check(waitFor { asked.count == 2 }, "421 no: Continue asks again")
    check(waitFor { finished(t) }, "421 no: and ends again")
}

// Every reason is put into words.
do {
    let reasons: [RemoteSearch.Reason] = [.depthLimit, .folderLimit, .pageLimit, .resultLimit, .timeLimit, .folderTimeout("/slow"),
                                          .connection("Connection lost"), .needsSharedConnection("Too many"), .startFolder("Permission denied"),
                                          .skipped(3), .skippedAndDepth(3)]
    var texts = Set<String>()
    for r in reasons {
        let t = ServerSearch.describe(r)
        check(!t.isEmpty && !t.contains("Reason") && !t.contains("("+"depth"), "reason has words: \(t)")
        texts.insert(t)
    }
    check(texts.count == reasons.count, "the reasons are told apart")
    check(ServerSearch.describe(.depthLimit).contains("12"), "depth: says how deep it went and that deeper folders were not searched")
    check(ServerSearch.describe(.skippedAndDepth(3)).contains("3") && ServerSearch.describe(.skippedAndDepth(3)).contains("12"), "skipped and depth: both numbers")
    check(ServerSearch.describe(.folderTimeout("/slow")).contains("/slow"), "folder timeout names the folder")
    check(ServerSearch.describe(.connection("Connection lost")).contains("Connection lost"), "connection says the error")
}

// Helpers of the list.
do {
    check(ServerSearch.parent(of: "/a/b/c.txt") == "/a/b", "parent of a deep path")
    check(ServerSearch.parent(of: "/c.txt") == "/", "parent of a path in the root")
    let s = ServerSearch()
    s.start(query: "report", countsPages: false, make: { _ in runner(FakeServer(basic)) }, confirmShared: noConfirm)
    check(waitFor { finished(s) }, "replace: the search ends")
    s.replaceHits(inFolder: "/a", with: [])
    check(paths(s) == ["/report.txt", "/a/c/deep-report.txt"], "replace: the finds of one folder are replaced: \(paths(s))")
}

// Hidden finds: only the part of the path below the searched folder counts (a find inside .config is shown).
do {
    func hit(_ path: String) -> RemoteSearch.Hit {
        var a = RemoteAttributes(); a.permissions = 0o100644
        return RemoteSearch.Hit(path: path, entry: RemoteEntry(name: String(path.split(separator: "/").last!), longName: "", attributes: a))
    }
    let hits = [hit("/home/x/.config/app/report.txt"), hit("/home/x/.config/.cache/report.txt"), hit("/home/x/.config/.report.txt"), hit("/home/x/docs/report.txt"), hit("/home/x/docs/other.txt")]
    func names(_ scope: String, _ text: String, _ hidden: Bool) -> [String] {
        ServerSearch.shownHits(hits.filter { $0.path.hasPrefix(scope.hasSuffix("/") ? scope : scope + "/") }, scope: scope, text: text, showHidden: hidden).map(\.path)
    }
    check(names("/home/x/.config", "report", false) == ["/home/x/.config/app/report.txt"], "hidden: inside a hidden folder the finds are shown: \(names("/home/x/.config", "report", false))")
    check(names("/home/x/.config/", "report", false) == ["/home/x/.config/app/report.txt"], "hidden: a scope with a slash works too")
    check(names("/home/x", "report", false) == ["/home/x/docs/report.txt"], "hidden: below a visible folder hidden ones are left out: \(names("/home/x", "report", false))")
    check(names("/home/x", "report", true).count == 4, "hidden: shown when hidden files are shown")
    check(names("/home/x", "REPORT", true).count == 4 && names("/home/x", "", true).isEmpty, "the text narrows the finds, case does not matter, empty shows none")
    check(ServerSearch.relativePath("/a/b", below: "/") == "a/b" && ServerSearch.relativePath("/a/b", below: "/a") == "b" && ServerSearch.relativePath("/x", below: "/a") == "/x", "relative path")
}

// The same server: protocol, user, host and port, not the path.
do {
    func same(_ a: String, _ b: String) -> Bool { ServerSearch.sameServer(URL(string: a)!, URL(string: b)!) }
    check(same("sftp://u@host/backup", "sftp://u@host/other"), "same server: the path does not matter")
    check(same("sftp://u@Host:22/backup", "sftp://u@host:22/backup"), "same server: the host in any case")
    check(!same("sftp://u@host/backup", "sftp://u@other/backup"), "other host")
    check(!same("sftp://u@host/backup", "sftp://v@host/backup"), "other user")
    check(!same("sftp://u@host/backup", "ftp://u@host/backup"), "other protocol")
    check(!same("sftp://u@host:22/backup", "sftp://u@host:2222/backup"), "other port")
}

// The address a saved search keeps: no password, only protocol, user, host, port and path.
do {
    check(ServerSearch.address(of: URL(string: "sftp://u:secret@host:2222/home/x")!) == "sftp://u@host:2222/home/x", "address: the password is left out")
    check(ServerSearch.address(of: URL(string: "ftp://host/")!) == "ftp://host/", "address: no user, root")
    check(ServerSearch.address(of: URL(string: "s3://KEY:SECRET@s3.example.com/bucket/dir")!) == "s3://KEY@s3.example.com/bucket/dir", "address: the S3 secret is left out")
    check(ServerSearch.address(of: URL(string: "sftp://u@host/a%20b")!) == "sftp://u@host/a%20b", "address: the path keeps its spaces encoded")
    check(ServerSearch.address(of: URL(fileURLWithPath: "/tmp")) == nil && ServerSearch.address(of: URL(string: "mtp://phone/x")!) == nil, "address: only SFTP, FTP and S3")
}

// The text of the field changes: finds are narrowed, or the old search goes.
do {
    check(ServerSearch.narrows("report", to: "report 2024") && ServerSearch.narrows("report", to: "Annual-REPORT") && ServerSearch.narrows(" report ", to: "report"), "narrows: the new text contains the old one")
    check(!ServerSearch.narrows("report", to: "repor") && !ServerSearch.narrows("report", to: "") && !ServerSearch.narrows("", to: "x") && !ServerSearch.narrows("report", to: "invoice"), "narrows: anything else does not")
    let s = ServerSearch()
    s.textChanged(to: "x")   // nothing to do
    s.start(query: "report", countsPages: false, make: { _ in runner(FakeServer(basic)) }, confirmShared: noConfirm)
    check(waitFor { finished(s) }, "text: the search ends")
    s.textChanged(to: "report-a")
    check(s.hits.count == 3 && s.query == "report", "text: a text that contains the searched one keeps the finds")
    s.textChanged(to: "repor")
    check(s.hits.isEmpty && s.result == nil && !s.canContinue && s.query == "", "text: another text ends the old search: no finds, no Continue")
    if case .idle = s.phase { check(true, "text: idle") } else { check(false, "text: idle") }

    // A running one is cancelled and its late answers are dropped.
    let seen = Seen()
    let slow = FakeServer(basic)
    slow.held = ["/a"]
    let t = ServerSearch()
    t.start(query: "report", countsPages: false, make: { _ in runner(slow, seen) }, confirmShared: noConfirm)
    check(waitFor { t.hits.count == 1 }, "text running: the first find")
    t.textChanged(to: "invoice")
    check(seen.cancels[0].isCancelled, "text running: the old search is cancelled")
    slow.release()
    pump(0.3)
    check(t.hits.isEmpty && t.result == nil, "text running: nothing comes late")
}

// The number in the bar is the shown finds.
do {
    let s = ServerSearch()
    check(s.statusText(shown: 7).contains("7"), "status: the number given is the one told")
}

// Esc: Cancel first, the next Esc ends the search at once, also while it is cancelling or connecting.
do {
    let slow = FakeServer(basic)
    slow.held = ["/a"]
    let s = ServerSearch()
    check(s.escapeStep == .end, "esc: no search, ends")
    s.start(query: "report", countsPages: false, make: { _ in runner(slow) }, confirmShared: noConfirm)
    check(s.escapeStep == .cancel, "esc: running, cancels")
    check(waitFor { s.hits.count == 1 }, "esc: the first find")
    s.cancel()
    if case .cancelling = s.phase { check(s.escapeStep == .end, "esc: cancelling, the second Esc ends") } else { check(false, "esc: cancelling") }
    s.reset()
    if case .idle = s.phase { check(true, "esc: ended at once") } else { check(false, "esc: ended at once") }
    slow.release()
    pump(0.3)
    check(s.hits.isEmpty && s.result == nil, "esc: late answers are dropped")
    let t = ServerSearch()
    t.start(query: "report", countsPages: false, make: { _ in runner(FakeServer(basic)) }, confirmShared: noConfirm)
    check(waitFor { finished(t) }, "esc: finished")
    check(t.escapeStep == .end, "esc: finished, ends")
}

// Continue that cannot connect keeps where the search stood; the next Continue goes on from there.
do {
    final class Flag: @unchecked Sendable { var connectFails = false }
    let flag = Flag()
    let slow = FakeServer(basic)
    slow.held = ["/a"]
    let inner = runner(slow)
    let make: (Bool) -> ServerSearch.Runner = { _ in
        { query, resume, cancel, update in
            if flag.connectFails { return RemoteSearch.notStarted(in: "/", message: "No route", resume: resume) }
            return inner(query, resume, cancel, update)
        }
    }
    let s = ServerSearch()
    s.start(query: "report", countsPages: false, make: make, confirmShared: noConfirm)
    check(waitFor { s.hits.count == 1 }, "reconnect: the first find")
    s.cancel()
    check(waitFor { finished(s) }, "reconnect: cancelled")
    slow.release()
    slow.held = []
    let before = s.result?.state.pending.map(\.path) ?? []
    flag.connectFails = true
    s.continueSearch()
    check(waitFor { if case .incomplete(.connection)? = s.result?.outcome { return true }; return false }, "reconnect: Continue that cannot connect says so")
    check(s.result?.state.pending.map(\.path) == before && s.found == 1 && s.hits.count == 1, "reconnect: the state is the one before: \(String(describing: s.result?.state.pending.map(\.path))) vs \(before)")
    check(s.canContinue, "reconnect: Continue is still offered")
    flag.connectFails = false
    s.continueSearch()
    check(waitFor { finished(s) }, "reconnect: the next Continue ends")
    check(paths(s) == all && s.hits.count == 3 && s.found == 3, "reconnect: all finds, none twice, the count is right: \(s.hits.count) \(s.found)")
    // A first search that cannot connect still starts from the start folder.
    let n = RemoteSearch.notStarted(in: "/x", message: "No route")
    check(n.state.pending.map(\.path) == ["/x"] && n.canContinue, "not started: the start folder is to do")
}

// A delete or rename in the searched folder or in a found folder takes the finds with it.
do {
    func hit(_ path: String) -> RemoteSearch.Hit {
        var a = RemoteAttributes(); a.permissions = 0o100644
        return RemoteSearch.Hit(path: path, entry: RemoteEntry(name: String(path.split(separator: "/").last!), longName: "", attributes: a))
    }
    let s = ServerSearch()
    s.start(query: "report", countsPages: false, make: { _ in runner(FakeServer(basic)) }, confirmShared: noConfirm)
    check(waitFor { finished(s) }, "gone: the search ends")
    // Delete in the searched folder "/": /report.txt is gone, /a stays.
    s.replaceHits(inFolder: "/", with: [], names: ["a"])
    check(paths(s) == all.filter { $0 != "/report.txt" }, "gone: a deleted find in the start folder disappears: \(paths(s))")
    // Rename: the old name goes, the new one is listed.
    s.replaceHits(inFolder: "/", with: [hit("/report2.txt")], names: ["a", "report2.txt"])
    check(paths(s).contains("/report2.txt") && !paths(s).contains("/report.txt"), "gone: a renamed find is replaced")
    // Folder /a deleted or renamed: its finds go, also the deep ones.
    s.replaceHits(inFolder: "/", with: [], names: ["b"])
    check(!paths(s).contains { $0.hasPrefix("/a/") }, "gone: finds inside a deleted folder disappear: \(paths(s))")
    check(ServerSearch.keepsHit("/a/c/x.txt", whenFolderChanged: "/a", names: ["c"]), "gone: finds in a folder that stays are kept")
    check(!ServerSearch.keepsHit("/a/c/x.txt", whenFolderChanged: "/a", names: ["d"]), "gone: finds in a renamed folder go")
    check(ServerSearch.keepsHit("/ab/x.txt", whenFolderChanged: "/a", names: []), "gone: a sibling with the same prefix is not touched")
}

// The answer to the finds of a folder read again belongs to the search it was asked in.
do {
    let s = ServerSearch()
    s.start(query: "report", countsPages: false, make: { _ in runner(FakeServer(basic)) }, confirmShared: noConfirm)
    check(waitFor { finished(s) }, "recheck: the search ends")
    let old = s.generation
    s.replaceHits(inFolder: "/a", with: [], ifGeneration: old)
    check(paths(s) == ["/report.txt", "/a/c/deep-report.txt"], "recheck: the same search is updated")
    s.start(query: "report", countsPages: false, make: { _ in runner(FakeServer(basic)) }, confirmShared: noConfirm)
    check(waitFor { finished(s) }, "recheck: a new search ends")
    s.replaceHits(inFolder: "/a", with: [], ifGeneration: old)
    check(paths(s) == all, "recheck: the answer of an old search is thrown away: \(paths(s))")
}

if failures > 0 { print("\(failures) FAILED"); exit(1) }
print("all passed")
