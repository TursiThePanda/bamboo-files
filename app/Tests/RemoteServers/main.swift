import Foundation

// Run with scripts/test.sh. Compiled with the real S3.swift and FTP.swift (and what they need;
// Stubs.swift stands in for Keychain, Settings and the like).
// Folder removal after a merge against canned server answers: a tiny server on 127.0.0.1 answers
// the real S3Client (HTTP) and the real FTPClient (control connection) with what a test says.

// Started again by the SFTP tests in the place of ssh (its first argument is ssh's "-x").
if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "-x" { FakeSFTP.run() }

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

// MARK: A canned server (Loopback.swift)

// MARK: S3

/// Runs removeEmptyDirectory("/bkt/dir") against a server whose raw listing holds `keys`.
func s3Remove(keys: [String], listStatus: Int = 200) -> (threw: Bool, requests: [String]) {
    let requests = Log()
    let server = s3Server(requests) { method, _ in
        if method == "GET" { return listStatus == 200 ? listing(keys) : (listStatus, "<Error><Code>AccessDenied</Code><Message>no</Message></Error>") }
        return (204, "")
    }
    var threw = false
    do { try s3Client(server).removeEmptyDirectory("/bkt/dir") } catch { threw = true }
    return (threw, requests.all)
}

func deletes(_ requests: [String]) -> [String] { requests.filter { $0.hasPrefix("DELETE") } }

do {
    let r = s3Remove(keys: ["dir/"])
    check(!r.threw, "S3: a folder with only its own marker is removed")
    check(deletes(r.requests) == ["DELETE /bkt/dir/"], "S3: and exactly the marker is deleted")
    check(r.requests.first?.hasPrefix("GET /bkt?") == true && r.requests.first?.contains("prefix=dir%2F") == true
          && r.requests.first?.contains("max-keys=2") == true, "S3: the check is a raw listing under the prefix with max-keys 2")
}
do {
    let r = s3Remove(keys: [])
    check(!r.threw && deletes(r.requests).isEmpty, "S3: a folder with no marker at all is empty: nothing to delete, no error")
}
do {
    let r = s3Remove(keys: ["dir/", "dir//x"])
    check(r.threw, "S3: the marker plus a \"dir//x\" key is not empty")
    check(deletes(r.requests).isEmpty, "S3: and the marker is not deleted then")
}
do {
    let r = s3Remove(keys: ["dir//x"])
    check(r.threw && deletes(r.requests).isEmpty, "S3: a lone \"dir//x\" (list() leaves it out) stops the delete")
}
do {
    let r = s3Remove(keys: ["dir/file.txt"])
    check(r.threw && deletes(r.requests).isEmpty, "S3: a file in the folder stops the delete")
}
do {
    let r = s3Remove(keys: ["dir/", "dir/file.txt"])
    check(r.threw && deletes(r.requests).isEmpty, "S3: the marker plus a file stops the delete")
}
do {
    let r = s3Remove(keys: ["dir/"], listStatus: 403)
    check(r.threw && deletes(r.requests).isEmpty, "S3: a listing the server refuses deletes nothing")
}

// Is the name taken? Only a 404 is a no (#63, #70).
func s3Present(head: Int, listed: [String] = [], listStatus: Int = 200) -> Bool? {
    let server = s3Server(Log()) { method, _ in
        method == "HEAD" ? (head, "") : (listStatus == 200 ? listing(listed) : (listStatus, ""))
    }
    return try? s3Client(server).isPresent("/bkt/a.txt")
}
check(s3Present(head: 200) == true, "S3: an object that is there")
check(s3Present(head: 404) == false, "S3: 404 and an empty listing: not there")
check(s3Present(head: 404, listed: ["a.txt/x"]) == true, "S3: a folder of that name")
check(s3Present(head: 403) == nil, "S3: 403 is not a no")
check(s3Present(head: 503) == nil, "S3: 503 is not a no")
check(s3Present(head: 404, listStatus: 503) == nil, "S3: a listing that fails is not a no")

// A HEAD that fails must not turn a file into an empty folder: the rename "worked" then and moved nothing.
do {
    let requests = Log()
    let server = s3Server(requests) { method, _ in method == "HEAD" ? (503, "") : listing([]) }
    var threw = 0
    do { try s3Client(server).rename("/bkt/.tmp", to: "/bkt/a.txt") } catch { threw += 1 }
    do { try s3Client(server).removeRecursively("/bkt/a.txt") } catch { threw += 1 }
    check(threw == 2 && deletes(requests.all).isEmpty, "S3: rename and delete stop when the server does not answer the HEAD")
}
do {
    let server = s3Server(Log()) { method, _ in method == "HEAD" ? (404, "") : listing([]) }
    var threw = false
    do { try s3Client(server).rename("/bkt/.tmp", to: "/bkt/a.txt") } catch { threw = true }
    check(threw, "S3: a rename of nothing is an error")
}

// MARK: FTP

/// A fake FTP server: login and FEAT are answered; `rmd` answers RMD. Every command is recorded.
func ftpServer(_ commands: Log, rmd: @escaping @Sendable (String) -> String) -> Loopback {
    Loopback { fd in
        writeAll(fd, "220 canned\r\n")
        while let line = readLine(fd) {
            commands.add(line)
            let verb = line.split(separator: " ").first.map { $0.uppercased() } ?? ""
            let arg = line.count > verb.count ? String(line.dropFirst(verb.count + 1)) : ""
            switch verb {
            case "USER": writeAll(fd, "331 password please\r\n")
            case "PASS": writeAll(fd, "230 in\r\n")
            case "FEAT": writeAll(fd, "211-Features:\r\n UTF8\r\n211 End\r\n")
            case "OPTS", "TYPE", "NOOP": writeAll(fd, "200 ok\r\n")
            case "RMD": writeAll(fd, rmd(arg))
            case "QUIT": writeAll(fd, "221 bye\r\n"); return
            default: writeAll(fd, "502 not here\r\n")
            }
        }
    }
}

func ftpClient(_ server: Loopback) throws -> FTPClient {
    let target = RemoteTarget(URL(string: "ftp://u@127.0.0.1:\(server.port)/")!)!
    return try FTPClient(target: target, config: FTPConfig(), password: "p")
}

/// The folders a fake server still has; RMD takes a folder out only when `nonEmpty` does not hold it.
final class Folders: @unchecked Sendable {
    private let lock = NSLock()
    private var names: Set<String>
    private let nonEmpty: Set<String>
    init(_ names: Set<String>, nonEmpty: Set<String>) { self.names = names; self.nonEmpty = nonEmpty }
    var present: Set<String> { lock.withLock { names } }
    func rmd(_ path: String) -> String {
        lock.withLock {
            if nonEmpty.contains(path) { return "550 \(path): Directory not empty\r\n" }
            guard names.remove(path) != nil else { return "550 \(path): No such file or directory\r\n" }
            return "250 RMD command successful\r\n"
        }
    }
}

do {
    let commands = Log()
    let folders = Folders(["/in/full", "/in/empty"], nonEmpty: ["/in/full"])
    let server = ftpServer(commands, rmd: folders.rmd)
    let client = try ftpClient(server)
    var reply: Int?
    do { try client.removeEmptyDirectory("/in/full") } catch FTPError.reply(let code, _) { reply = code } catch {}
    check(reply == 550, "FTP: RMD answered 550 on a folder with something in it: removeEmptyDirectory throws that reply")
    check(folders.present == ["/in/full", "/in/empty"], "FTP: and the folder is still there")
    check(commands.all.contains("RMD /in/full"), "FTP: the client asked with RMD")
    var threw = false
    do { try client.removeEmptyDirectory("/in/empty") } catch { threw = true }
    check(!threw && folders.present == ["/in/full"], "FTP: an empty folder (RMD 250) is removed, the full one stays")
    // The merge calls removeEmptyDirectory with try? (ServerMergeStore.removeIfEmpty): the 550 must not
    // be turned into a delete of the contents by anything the client does next.
    _ = try? client.removeEmptyDirectory("/in/full")
    check(!commands.all.contains { $0.hasPrefix("DELE") || $0.hasPrefix("RNFR") || $0.hasPrefix("LIST") || $0.hasPrefix("MLSD") },
          "FTP: after 550 the client sends no DELE, rename or listing to get rid of the folder")
    client.close()
}

// Is the name taken? A server that hides what it means behind 550, one that hangs up.
do {
    let server = Loopback { fd in
        writeAll(fd, "220 canned\r\n")
        while let line = readLine(fd) {
            switch line.split(separator: " ").first.map({ $0.uppercased() }) ?? "" {
            case "USER": writeAll(fd, "331 password please\r\n")
            case "PASS": writeAll(fd, "230 in\r\n")
            case "FEAT": writeAll(fd, "211-Features:\r\n UTF8\r\n MLST type*;size*;\r\n211 End\r\n")
            case "OPTS", "TYPE", "NOOP": writeAll(fd, "200 ok\r\n")
            case "MLST":
                if line.hasSuffix("/there.txt") { writeAll(fd, "250-Listing\r\n type=file;size=3; /in/there.txt\r\n250 End\r\n") }
                else if line.hasSuffix("/hangup.txt") { writeAll(fd, "421 idle too long\r\n"); return }
                else { writeAll(fd, "550 no\r\n") }
            case "QUIT": writeAll(fd, "221 bye\r\n"); return
            default: writeAll(fd, "502 not here\r\n")
            }
        }
    }
    let client = try ftpClient(server)
    check((try? client.isPresent("/in/there.txt")) == true, "FTP: a file that is there")
    check((try? client.isPresent("/in/refused.txt")) == nil, "FTP: 550, and the folder cannot be listed: not a no")
    check((try? client.isPresent("/in/hangup.txt")) == nil, "FTP: a server that closes the idle connection: not a no")
}

// MARK: FTP login: the password question (BAM-117)

/// A fake FTP server that wants the password "good" for any user but "anonymous".
func ftpLoginServer(_ commands: Log) -> Loopback {
    Loopback { fd in
        writeAll(fd, "220 canned\r\n")
        var anonymous = false
        while let line = readLine(fd) {
            commands.add(line)
            let verb = line.split(separator: " ").first.map { $0.uppercased() } ?? ""
            let arg = line.count > verb.count ? String(line.dropFirst(verb.count + 1)) : ""
            switch verb {
            case "USER": anonymous = arg == "anonymous"; writeAll(fd, "331 password please\r\n")
            case "PASS": writeAll(fd, anonymous || arg == "good" ? "230 in\r\n" : "530 Login incorrect\r\n")
            case "FEAT": writeAll(fd, "211-Features:\r\n UTF8\r\n211 End\r\n")
            case "OPTS", "TYPE", "NOOP": writeAll(fd, "200 ok\r\n")
            case "QUIT": writeAll(fd, "221 bye\r\n"); return
            default: writeAll(fd, "502 not here\r\n")
            }
        }
    }
}

/// Answers the password question from a list (nil: cancel) and records what was asked.
final class Answers: @unchecked Sendable {
    private let lock = NSLock()
    private var left: [String?]
    private let remember: Bool
    private(set) var asked: [Bool] = []   // `wrong` of each question
    init(_ answers: [String?], remember: Bool = false) { left = answers; self.remember = remember }
    func next(wrong: Bool) -> (password: String, remember: Bool)? {
        lock.withLock {
            asked.append(wrong)
            guard !left.isEmpty, let a = left.removeFirst() else { return nil }
            return (a, remember)
        }
    }
}

func ftpURL(_ server: Loopback, user: String = "u") -> URL { URL(string: "ftp://\(user)@127.0.0.1:\(server.port)/")! }

do {
    let sessions = FTPSessions.shared
    let server = ftpLoginServer(Log())
    let url = ftpURL(server)
    let target = RemoteTarget(url)!

    // No saved password: the question is asked, the answer is used and kept for the next connection.
    sessions.register(target, config: FTPConfig())
    let a1 = Answers(["good"])
    sessions.setPasswordAsker { _, wrong, _ in a1.next(wrong: wrong) }
    let c1 = try sessions.client(for: url)
    check(a1.asked == [false], "FTP login: a server without a password is asked for it once")
    check((try? sessions.client(for: url)) === c1 && a1.asked.count == 1, "FTP login: the live connection is reused, no second question")
    c1.close()
    _ = try sessions.client(for: url)
    check(a1.asked.count == 1, "FTP login: …and a later connection without a new question")

    // A wrong answer: asked again, saying so; the right one then works.
    sessions.register(target, config: FTPConfig())
    let a2 = Answers(["bad", "good"])
    sessions.setPasswordAsker { _, wrong, _ in a2.next(wrong: wrong) }
    var ok = false
    do { _ = try sessions.client(for: url); ok = true } catch {}
    check(ok && a2.asked == [false, true], "FTP login: a refused password (530) is asked for again as wrong, then accepted")

    // Cancel: an error, and no question again until the person connects.
    sessions.register(target, config: FTPConfig())
    let a3 = Answers([nil, "good"])
    sessions.setPasswordAsker { _, wrong, _ in a3.next(wrong: wrong) }
    var reply: Int?
    do { _ = try sessions.client(for: url) } catch FTPError.reply(let code, _) { reply = code } catch {}
    check(reply == 530 && a3.asked == [false], "FTP login: cancelling the question ends in the 530 error")
    for _ in 0..<3 { _ = try? sessions.client(for: url) }
    check(a3.asked.count == 1, "FTP login: after Cancel later requests (listing, search, sidebar) do not ask again")
    sessions.allowPasswordQuestion(target)
    var again = false
    do { _ = try sessions.client(for: url); again = true } catch {}
    check(again && a3.asked.count == 2, "FTP login: connecting on purpose asks again")

    // Look-only edit keeps the connection; an edit of the login drops it.
    let before = try sessions.client(for: url)
    sessions.register(target, config: FTPConfig(), reset: false)
    check((try? sessions.client(for: url)) === before, "FTP login: a changed icon, color or name keeps the connection")
    sessions.register(target, config: FTPConfig(), reset: true)
    let a4 = Answers(["good"])
    sessions.setPasswordAsker { _, wrong, _ in a4.next(wrong: wrong) }
    let after = try sessions.client(for: url)
    check(after !== before && a4.asked == [false], "FTP login: a changed login drops the connection and the typed password")

    // Anonymous FTP has nobody to ask.
    let anon = RemoteTarget(URL(string: "ftp://127.0.0.1:\(server.port)/")!)!
    sessions.register(anon, config: FTPConfig())
    let a5 = Answers(["good"])
    sessions.setPasswordAsker { _, wrong, _ in a5.next(wrong: wrong) }
    _ = try? sessions.client(for: URL(string: "ftp://127.0.0.1:\(server.port)/")!)
    check(a5.asked.isEmpty, "FTP login: anonymous login never asks")
    sessions.setPasswordAsker(nil)

    // "Remember" saves to the Keychain only after the server accepted the password.
    let id = UUID()
    var saved = FTPConfig(); saved.serverID = id
    _ = Keychain.set("old", for: id)
    sessions.register(target, config: saved)
    let a6 = Answers(["bad", nil], remember: true)
    sessions.setPasswordAsker { _, wrong, _ in a6.next(wrong: wrong) }
    sessions.disconnect(target)
    _ = try? sessions.client(for: url)
    check(a6.asked.count == 2 && Keychain.get(id) == "old", "FTP login: a wrong password with Remember, then Cancel, leaves the Keychain as it was")
    sessions.allowPasswordQuestion(target)
    Keychain.delete(id)
    sessions.register(target, config: saved)
    let a7 = Answers(["bad", "good"], remember: true)
    sessions.setPasswordAsker { _, wrong, _ in a7.next(wrong: wrong) }
    _ = try? sessions.client(for: url)
    check(Keychain.get(id) == "good", "FTP login: an accepted password with Remember is saved")

    // The Remember box starts on only for a server that has a password in the Keychain, and a
    // question after a wrong password keeps what the person chose in the one before.
    final class Seen: @unchecked Sendable {
        let lock = NSLock(); var offered: [Bool?] = []; var answers: [(String, Bool)]
        init(_ a: [(String, Bool)]) { answers = a }
        func next(_ r: Bool?) -> (password: String, remember: Bool)? {
            lock.withLock { offered.append(r); return answers.isEmpty ? nil : answers.removeFirst() }
        }
    }
    let id2 = UUID()
    var saved2 = FTPConfig(); saved2.serverID = id2
    sessions.register(target, config: saved2)
    sessions.disconnect(target)
    sessions.allowPasswordQuestion(target)
    let s1 = Seen([("bad", false), ("bad", true)])
    sessions.setPasswordAsker { _, _, r in s1.next(r) }
    _ = try? sessions.client(for: url)
    check(s1.offered == [false, false, true], "FTP login: Remember starts off without a saved password, then keeps the last choice")
    check(Keychain.get(id2) == nil, "FTP login: a refused password is not saved")
    sessions.allowPasswordQuestion(target)
    _ = Keychain.set("old", for: id2)
    sessions.register(target, config: saved2)
    let s2 = Seen([("bad", false)])
    sessions.setPasswordAsker { _, _, r in s2.next(r) }
    _ = try? sessions.client(for: url)
    check(s2.offered == [true, false], "FTP login: Remember starts on when a password is saved")
    Keychain.delete(id2)
    sessions.allowPasswordQuestion(target)
    sessions.register(target, config: FTPConfig())
    let s3 = Seen([])
    sessions.setPasswordAsker { _, _, r in s3.next(r) }
    _ = try? sessions.client(for: url)
    check(s3.offered == [nil], "FTP login: no box without a saved server")
    // Connect to Server lends the typed password to the server's Keychain entry: that is not a saved one.
    sessions.allowPasswordQuestion(target)
    sessions.register(target, config: saved2)
    _ = Keychain.set("typed", for: id2)
    Askpass.lendPassword(to: id2, hadSaved: false)
    let s4 = Seen([("bad", false)])
    sessions.setPasswordAsker { _, _, r in s4.next(r) }
    _ = try? sessions.client(for: url)
    check(s4.offered == [false, false], "FTP login: a password lent for one connection does not turn Remember on")
    Askpass.lendPassword(to: id2, hadSaved: true)
    check(Askpass.hasSavedPassword(id2), "a lent password over a saved one: the saved one counts")
    Askpass.endLoan(of: id2)
    Keychain.delete(id2)
    check(!Askpass.hasSavedPassword(id2), "no saved password, no loan: none")
    check(Askpass.pendingID(for: id2) != id2 && Askpass.pendingID(for: id2) == Askpass.pendingID(for: id2), "pending id is stable and not the server's own")
    sessions.setPasswordAsker(nil)
    sessions.disconnect(target)
}

// MARK: S3 lists that are cut off (#149)
do {
    let page = "<ListBucketResult><IsTruncated>true</IsTruncated><Contents><Key>d/a.txt</Key><Size>18446744073709551615</Size></Contents>"
    for (what, token) in [("no token", ""), ("an empty token", "<NextContinuationToken/>"), ("the same token again", "<NextContinuationToken>t</NextContinuationToken>")] {
        let asked = Log()
        let server = Loopback { fd in
            // One request for each connection.
            guard let first = readLine(fd) else { return }
            asked.add(first)
            while let line = readLine(fd), !line.isEmpty {}
            // Past a few rounds it is an endless loop: the list ends, so that the test does too.
            let body = asked.all.count > 5 ? "<ListBucketResult><IsTruncated>false</IsTruncated></ListBucketResult>" : page + token + "</ListBucketResult>"
            writeAll(fd, "HTTP/1.1 200 OK\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n" + body)
        }
        var threw = false
        do { _ = try s3Client(server).list("/bucket/d") } catch { threw = true }
        check(threw && asked.all.count <= 2, "S3: a list cut off with \(what) is an error (\(asked.all.count) requests)")
    }
}

// MARK: numbers and paths a server makes up (#139, #140, #182)
do {
    check(FTPClient.passivePort("Entering Passive Mode (192,168,1,2,25,46)") == 25 * 256 + 46, "PASV: the port")
    check(FTPClient.passivePort("Entering Passive Mode (1,2,3,4,36028797018963968,1)") == nil, "PASV: a huge number is no port")
    check(FTPClient.passivePort("Entering Passive Mode (1,2,3,4,256,1)") == nil && FTPClient.passivePort("no numbers") == nil, "PASV: nor is one over a byte, or none")
    var a = RemoteAttributes()
    a.size = .max
    check(a.byteCount == nil, "a size of 2^64-1 is not known")
    a.size = UInt64(Int64.max)
    check(a.byteCount == .max, "the largest size there is")
    let target = RemoteTarget(URL(string: "sftp://host/")!)!
    check(target.url(path: "home/anna").absoluteString == "sftp://host/home/anna", "a relative path gives an address, not a crash")
}

// MARK: SFTP, against a small server in place of ssh
do {
    let target = RemoteTarget(URL(string: "sftp://test/")!)!
    let c = try SFTPClient(target: target, serverID: nil, program: URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path)
    defer { c.close() }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bamboo-sftp-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let local = dir.appendingPathComponent("up"), down = dir.appendingPathComponent("down")
    let data = Data((0..<100_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
    try data.write(to: local)
    func fails(_ work: () throws -> Void) -> Bool { do { try work(); return false } catch { return true } }

    check(!fails { try c.upload(local, to: "/good") { _ in true } }, "SFTP: a whole upload")
    try c.download("/good", to: down) { _ in true }
    check(try Data(contentsOf: down) == data, "SFTP: and it comes back the same")
    check(fails { try c.upload(local, to: "/full") { _ in true } }, "SFTP: an upload whose end the server refuses is an error (#121)")
    check(fails { try c.upload(local, to: "/cut") { _ in true } }, "SFTP: so is one that is shorter on the server")
    check(!fails { try c.upload(local, to: "/mute") { _ in true } }, "SFTP: a server that does not tell the size is believed")
    try c.download("/zero", to: down) { _ in true }
    check(try Data(contentsOf: down) == FakeSFTP.zeroText, "SFTP: a file said to be empty is read to its end (#165)")
    check(fails { _ = try c.realPath("relative") }, "SFTP: a relative real path is refused (#139)")
    check(try c.realPath(".") == "/home", "SFTP: a whole one is taken")

    // Deleting with progress: the count, each step, Cancel, and the link that is not followed.
    check(try c.removalSteps("/tree", check: {}) == 6, "SFTP: a folder is counted with all in it, a link as one")
    var steps: [String] = []
    check(stops { try c.removeRecursively("/tree") { name in if steps.count == 2 { throw CancellationError() }; steps.append(name) } }, "SFTP: a delete can be stopped")
    func gone() throws -> [String] {
        try c.download("/log", to: down) { _ in true }
        return try String(contentsOf: down, encoding: .utf8).split(separator: "\n").map(String.init)
    }
    let first = try gone()
    check(steps == ["tree", "a"] && first == ["/tree/a"], "SFTP: and then nothing more goes")
    let left = try c.removalSteps("/tree", check: {})
    steps = []
    try c.removeRecursively("/tree") { steps.append($0) }
    check(left == 5 && steps.count == 5, "SFTP: as many steps as were counted (\(steps))")
    check(try gone().last == "/tree" && c.removalSteps("/kept", check: {}) == 2, "SFTP: the folder is gone, what its link points to stays")
    check(stops { _ = try c.removalSteps("/kept", check: { throw CancellationError() }) }, "SFTP: the counting can be stopped")
}

func stops(_ work: () throws -> Void) -> Bool {
    do { try work(); return false } catch is CancellationError { return true } catch { return false }
}

// MARK: Deleting with progress, S3 and FTP
do {
    let keys = ["dir/", "dir/a", "dir/b", "dir/in/c"]
    let requests = Log()
    let server = s3Server(requests) { method, _ in method == "HEAD" ? (404, "") : method == "GET" ? listing(keys) : (204, "") }
    let c = s3Client(server)
    check(try c.removalSteps("/bkt/dir", check: {}) == 4, "S3: every object under the folder is counted")
    check(try c.removalSteps("/bkt", check: {}) == 5, "S3: and the bucket itself")
    var steps: [String] = []
    try c.removeRecursively("/bkt/dir") { steps.append($0) }
    check(steps == ["dir", "a", "b", "c"] && deletes(requests.all).count == 4, "S3: each object is told before it goes (\(steps))")
    requests.clear()
    steps = []
    check(stops { try c.removeRecursively("/bkt/dir") { name in if steps.count == 2 { throw CancellationError() }; steps.append(name) } }
          && deletes(requests.all) == ["DELETE /bkt/dir/", "DELETE /bkt/dir/a"], "S3: a stopped delete sends no more")
}
do {
    let fake = FTPTree(["/tree": ["a", "in/", "link/"], "/tree/in": ["b", "c"], "/tree/link": ["x"]], links: ["/tree/link"])
    let c = try ftpClient(fake.server)
    defer { c.close() }
    // The server shows the link as a folder, so what it points to is counted too: more than there is to delete.
    check(try c.removalSteps("/tree", check: {}) == 7, "FTP: a folder is counted with all in it")
    var steps: [String] = []
    check(stops { try c.removeRecursively("/tree") { name in if steps.count == 2 { throw CancellationError() }; steps.append(name) } }
          && fake.gone.all == ["/tree/a"], "FTP: a delete can be stopped (\(fake.gone.all))")
    steps = []
    try c.removeRecursively("/tree") { steps.append($0) }
    check(steps == ["tree", "in", "b", "c", "link"], "FTP: each item is told once (\(steps))")
    check(fake.gone.all == ["/tree/a", "/tree/in/b", "/tree/in/c", "/tree/in", "/tree/link", "/tree"], "FTP: a link goes as itself, not what it points to (\(fake.gone.all))")
}

/// A fake FTP server that lists `tree` (folder -> names, "/" at the end of a folder's) and deletes from it.
/// `links`: shown as folders, but DELE takes them.
final class FTPTree: @unchecked Sendable {
    let gone = Log()
    private let lock = NSLock()
    private var tree: [String: [String]]
    private let links: Set<String>
    private var dataServers: [Loopback] = []
    private(set) var server: Loopback!

    init(_ tree: [String: [String]], links: Set<String>) {
        self.tree = tree
        self.links = links
        server = Loopback { [unowned self] fd in self.serve(fd) }
    }

    private final class Payload: @unchecked Sendable { let ready = DispatchSemaphore(value: 0), sent = DispatchSemaphore(value: 0); var text = "" }

    private func remove(_ path: String, folder: Bool) -> Bool {
        lock.withLock {
            let isFolder = tree[path] != nil && !links.contains(path)
            guard isFolder == folder, !folder || tree[path]?.isEmpty == true else { return false }
            let parent = (path as NSString).deletingLastPathComponent, name = (path as NSString).lastPathComponent
            tree[parent]?.removeAll { $0 == name || $0 == name + "/" }
            tree[path] = nil
            gone.add(path)
            return true
        }
    }

    private func serve(_ fd: Int32) {
        writeAll(fd, "220 fake\r\n")
        var next = Payload()
        while let line = readLine(fd) {
            let verb = line.split(separator: " ").first.map { $0.uppercased() } ?? ""
            let arg = line.count > verb.count ? String(line.dropFirst(verb.count + 1)) : ""
            switch verb {
            case "USER": writeAll(fd, "331 password please\r\n")
            case "PASS": writeAll(fd, "230 in\r\n")
            case "FEAT": writeAll(fd, "211-Features:\r\n MLST type*;size*;modify*;\r\n UTF8\r\n211 End\r\n")
            case "OPTS", "TYPE", "NOOP": writeAll(fd, "200 ok\r\n")
            case "EPSV":
                let mine = Payload()
                next = mine
                let data = Loopback { dfd in
                    _ = mine.ready.wait(timeout: .now() + 5)
                    writeAll(dfd, mine.text)
                    mine.sent.signal()
                }
                lock.withLock { dataServers.append(data) }
                writeAll(fd, "229 Entering Extended Passive Mode (|||\(data.port)|)\r\n")
            case "MLSD":
                next.text = lock.withLock { tree[arg] ?? [] }.map {
                    $0.hasSuffix("/") ? "type=dir; \($0.dropLast())\r\n" : "type=file;size=1; \($0)\r\n"
                }.joined()
                writeAll(fd, "150 here it comes\r\n")
                next.ready.signal()
                _ = next.sent.wait(timeout: .now() + 5)
                writeAll(fd, "226 done\r\n")
            case "MLST":
                let kind = lock.withLock { tree[arg] != nil } ? "dir" : "file"
                writeAll(fd, "250-Here\r\n type=\(kind);size=1; \(arg)\r\n250 End\r\n")
            case "DELE": writeAll(fd, remove(arg, folder: false) ? "250 gone\r\n" : "550 a folder\r\n")
            case "RMD": writeAll(fd, remove(arg, folder: true) ? "250 gone\r\n" : "550 not empty\r\n")
            case "QUIT": writeAll(fd, "221 bye\r\n"); return
            default: writeAll(fd, "502 not here\r\n")
            }
        }
    }
}

if failures > 0 { print("\(failures) FAILED"); exit(1) }
print("all ok")
