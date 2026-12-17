import Foundation

// Run with scripts/test.sh. Compiled with the real S3.swift and FTP.swift (and what they need;
// Stubs.swift stands in for Keychain, Settings and the like).
// Folder removal after a merge against canned server answers: a tiny server on 127.0.0.1 answers
// the real S3Client (HTTP) and the real FTPClient (control connection) with what a test says.

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

// MARK: A canned server

final class Log: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    func add(_ s: String) { lock.withLock { items.append(s) } }
    var all: [String] { lock.withLock { items } }
    func clear() { lock.withLock { items = [] } }
}

/// Listens on a free port of 127.0.0.1; `serve` runs on a thread of its own for each connection.
final class Loopback: @unchecked Sendable {
    let port: Int
    private let listener: Int32

    init(serve: @escaping @Sendable (Int32) -> Void) {
        let sock = socket(AF_INET, SOCK_STREAM, 0)
        var yes: Int32 = 1
        setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0
        let bound = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        precondition(bound == 0 && listen(sock, 16) == 0, "cannot listen on 127.0.0.1")
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(sock, $0, &len) } }
        port = Int(UInt16(bigEndian: addr.sin_port))
        let fd = sock; listener = sock
        Thread.detachNewThread {
            while true {
                let c = accept(fd, nil, nil)
                if c < 0 { return }
                Thread.detachNewThread { serve(c); close(c) }
            }
        }
    }

    deinit { close(listener) }
}

func readByte(_ fd: Int32) -> UInt8? {
    var b: UInt8 = 0
    return read(fd, &b, 1) == 1 ? b : nil
}

/// A line up to its LF, without CR LF; nil at the end of the connection.
func readLine(_ fd: Int32) -> String? {
    var bytes: [UInt8] = []
    while let b = readByte(fd) {
        if b == 0x0A { if bytes.last == 0x0D { bytes.removeLast() }; return String(decoding: bytes, as: UTF8.self) }
        bytes.append(b)
    }
    return nil
}

func writeAll(_ fd: Int32, _ text: String) {
    let data = Array(text.utf8)
    var done = 0
    while done < data.count {
        let n = data[done...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        if n <= 0 { return }
        done += n
    }
}

// MARK: S3

/// What the fake S3 service answers to one request: status and body.
typealias S3Answer = (status: Int, body: String)

func listing(_ keys: [String]) -> S3Answer {
    let contents = keys.map { "<Contents><Key>\($0)</Key><Size>0</Size></Contents>" }.joined()
    return (200, "<?xml version=\"1.0\"?><ListBucketResult><Name>bkt</Name><IsTruncated>false</IsTruncated>\(contents)</ListBucketResult>")
}

/// A fake S3 that answers every list with `answer`, and records "METHOD /path?query" of all requests.
func s3Server(_ requests: Log, answer: @escaping @Sendable (_ method: String, _ target: String) -> S3Answer) -> Loopback {
    Loopback { fd in
        guard let first = readLine(fd) else { return }
        let parts = first.split(separator: " ").map(String.init)
        var length = 0
        while let line = readLine(fd), !line.isEmpty {
            if line.lowercased().hasPrefix("content-length:") { length = Int(line.dropFirst(15).trimmingCharacters(in: .whitespaces)) ?? 0 }
        }
        for _ in 0..<length { _ = readByte(fd) }
        guard parts.count >= 2 else { return }
        requests.add("\(parts[0]) \(parts[1])")
        let (status, body) = answer(parts[0], parts[1])
        writeAll(fd, "HTTP/1.1 \(status) X\r\nContent-Type: application/xml\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)")
    }
}

func s3Client(_ server: Loopback) -> S3Client {
    let target = RemoteTarget(URL(string: "s3://KEY@127.0.0.1:\(server.port)/")!)!
    return S3Client(target: target, config: S3Config(region: "us-east-1", secure: false, serverID: nil), accessKey: "KEY", secretKey: "SECRET")
}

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

if failures > 0 { print("\(failures) FAILED"); exit(1) }
print("all ok")
