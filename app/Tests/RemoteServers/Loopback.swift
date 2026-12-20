import Foundation

// A tiny server on 127.0.0.1 for the tests that run the real S3Client and FTPClient
// (RemoteServers and RemoteSearch). Compiled together with Stubs.swift.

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

func s3Client(_ server: Loopback) -> S3Client {
    let target = RemoteTarget(URL(string: "s3://KEY@127.0.0.1:\(server.port)/")!)!
    return S3Client(target: target, config: S3Config(region: "us-east-1", secure: false, serverID: nil), accessKey: "KEY", secretKey: "SECRET")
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

