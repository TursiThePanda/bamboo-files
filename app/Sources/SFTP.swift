import Foundation

// SFTP over the Mac's own OpenSSH: Bamboo starts `ssh -s <host> sftp` (the way sshfs does) and
// speaks SFTP version 3 over its stdin and stdout. Logging in stays with ssh: keys, ssh-agent,
// ~/.ssh/config, known_hosts. Passwords and host key questions come to Bamboo through
// SSH_ASKPASS (see Askpass.swift).
//
// The client is blocking on purpose: it is used from the copy queue's worker thread and from
// detached tasks, never from the main thread.

/// One SFTP session: an ssh process and the requests going through it.
final class SFTPClient: @unchecked Sendable {
    let target: RemoteTarget
    private let process = Process()
    private let input: FileHandle
    private let lock = NSLock()
    private var nextID: UInt32 = 1
    private var pending: [UInt32: Pending] = [:]
    private var stderrText = ""
    private var closedReason: String?
    private var versionWaiter: Pending?

    fileprivate final class Pending {
        let done = DispatchSemaphore(value: 0)
        var type: UInt8 = 0
        var payload = Data()
        var error: Error?
    }

    /// Busy sending: ssh takes data, or will say that it cannot. Waiting for the lock would hold up whoever
    /// asks, also the main thread, for as long as the network stays silent (#109).
    var isAlive: Bool {
        guard process.isRunning else { return false }
        guard lock.try() else { return true }
        defer { lock.unlock() }
        return closedReason == nil
    }

    /// Starts ssh and waits until the server answers (a password dialog may come first).
    /// `program` is a seam for the tests: something that speaks SFTP without a server.
    init(target: RemoteTarget, serverID: UUID?, program: String = "/usr/bin/ssh") throws {
        self.target = target
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        input = stdin.fileHandleForWriting
        process.executableURL = URL(fileURLWithPath: program)
        var args = [
            "-x", "-a", "-T",
            "-o", "ClearAllForwardings=yes",
            "-o", "ServerAliveInterval=15",
            "-o", "ServerAliveCountMax=3",
            "-o", "ConnectTimeout=20",
        ]
        if let port = target.port { args += ["-p", String(port)] }
        if let user = target.user, !user.isEmpty { args += ["-l", user] }
        // "--" ends ssh's options: whatever the host is, it is read as the host.
        args += ["-s", "--", target.host, "sftp"]
        process.arguments = args
        let environment = Askpass.environment(for: target, serverID: serverID)
        process.environment = environment
        // The askpass helper's counter file is not needed once ssh has ended.
        let askpassState = environment["BAMBOO_ASKPASS_STATE"]
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        process.terminationHandler = { [weak self] proc in
            if let askpassState {
                try? FileManager.default.removeItem(atPath: askpassState)
                try? FileManager.default.removeItem(atPath: Askpass.rememberPath(askpassState))
                try? FileManager.default.removeItem(atPath: Askpass.jumpPath(askpassState))
                try? FileManager.default.removeItem(atPath: Askpass.cancelledPath(askpassState))
            }
            Askpass.settle(serverID: serverID, accepted: false)
            self?.fail(String(localized: "ssh ended (\(proc.terminationStatus))", comment: "ssh is the program; the number is its exit status"))
        }

        let reader = stdout.fileHandleForReading
        let errReader = stderr.fileHandleForReading
        try process.run()

        Thread.detachNewThread { [weak self] in self?.readLoop(reader) }
        Thread.detachNewThread { [weak self] in
            while true {
                let data = errReader.availableData
                if data.isEmpty { break }
                self?.lock.withLock {
                    guard let self else { return }
                    // Only the end matters for the error message; a chatty server must not make it grow.
                    self.stderrText += String(decoding: data, as: UTF8.self)
                    if self.stderrText.utf8.count > 65_536 { self.stderrText = String(self.stderrText.suffix(32_768)) }
                }
            }
        }

        // SSH_FXP_INIT, version 3. The answer has no request id.
        let waiter = Pending()
        lock.withLock { versionWaiter = waiter }
        var body = Data()
        body.appendUInt32(3)
        try write(type: 1, body: body)
        waiter.done.wait()
        if let error = waiter.error { throw error }
        guard waiter.type == 2 else { throw RemoteError.unexpected("no version") }
        // The server accepted the login: a password typed with Remember goes into the Keychain now.
        Askpass.settle(serverID: serverID, accepted: true)
    }

    // No deinit that closes: the read thread holds the client until ssh ends, so it would never
    // run while ssh is alive. Sessions are closed explicitly through close().

    func close() {
        if process.isRunning { process.terminate() }
    }

    // MARK: Transport

    private func write(type: UInt8, body: Data) throws {
        var packet = Data()
        packet.appendUInt32(UInt32(body.count + 1))
        packet.append(type)
        packet.append(body)
        try lock.withLock {
            if let reason = closedReason { throw RemoteError.connection(reason) }
            try input.write(contentsOf: packet)
        }
    }

    /// Sends a request; `wait` collects the answer. Several can be in flight. The caller keeps
    /// the ticket, because the answer may arrive before it starts waiting.
    private func send(_ type: UInt8, _ build: (inout Data) -> Void) throws -> Ticket {
        let pendingRequest = Pending()
        let id: UInt32 = lock.withLock {
            let id = nextID
            nextID &+= 1
            pending[id] = pendingRequest
            return id
        }
        var body = Data()
        body.appendUInt32(id)
        build(&body)
        do { try write(type: type, body: body) } catch {
            _ = lock.withLock { pending.removeValue(forKey: id) }
            throw error
        }
        return Ticket(pending: pendingRequest)
    }

    struct Ticket { fileprivate let pending: Pending }

    private func wait(_ ticket: Ticket) throws -> (type: UInt8, payload: Data) {
        let waiter = ticket.pending
        waiter.done.wait()
        if let error = waiter.error { throw error }
        return (waiter.type, waiter.payload)
    }

    private func request(_ type: UInt8, _ build: (inout Data) -> Void) throws -> (type: UInt8, payload: Data) {
        try wait(try send(type, build))
    }

    private func readLoop(_ handle: FileHandle) {
        var buffer = Data()
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            buffer.append(chunk)
            while buffer.count >= 4 {
                let length = Int(buffer.readUInt32(at: buffer.startIndex))
                // OpenSSH's own limit is 256 KB; a server announcing gigabytes would fill memory.
                if length > 1 << 20 {
                    fail(String(localized: "the server sent a packet of \(length) bytes", comment: "Shown after 'The connection to the server ended: '"))
                    close()
                    return
                }
                guard buffer.count >= 4 + length else { break }
                let start = buffer.startIndex + 4
                let packet = buffer.subdata(in: start..<(start + length))
                buffer.removeSubrange(buffer.startIndex..<(start + length))
                deliver(packet)
            }
        }
        fail(nil)
    }

    private func deliver(_ packet: Data) {
        guard let type = packet.first else { return }
        if type == 2 {
            let waiter = lock.withLock { () -> Pending? in
                defer { versionWaiter = nil }
                return versionWaiter
            }
            waiter?.type = type
            waiter?.done.signal()
            return
        }
        guard packet.count >= 5 else { return }
        let id = packet.readUInt32(at: packet.startIndex + 1)
        guard let waiter = lock.withLock({ pending.removeValue(forKey: id) }) else { return }
        waiter.type = type
        waiter.payload = packet.subdata(in: (packet.startIndex + 5)..<packet.endIndex)
        waiter.done.signal()
    }

    /// The connection is gone: every waiting request fails with what ssh said.
    private func fail(_ status: String?) {
        Thread.sleep(forTimeInterval: 0.1) // let stderr arrive first
        let (waiters, reason) = lock.withLock { () -> ([Pending], String) in
            if closedReason == nil { closedReason = Self.describe(stderrText, status: status) }
            var all = Array(pending.values)
            if let v = versionWaiter { all.append(v) }
            pending.removeAll()
            versionWaiter = nil
            return (all, closedReason!)
        }
        for waiter in waiters {
            waiter.error = RemoteError.connection(reason)
            waiter.done.signal()
        }
    }

    /// ssh's last words, turned into something a person can act on.
    private static func describe(_ stderr: String, status: String?) -> String {
        let lines = stderr.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("Warning: Permanently added") }
        let text = lines.joined(separator: "\n")
        if text.contains("REMOTE HOST IDENTIFICATION HAS CHANGED") {
            return String(localized: "The server's key has changed since the last connection. This can be an attack, or the server was reinstalled. If you know it was reinstalled, remove its old key with: ssh-keygen -R <host>", comment: "Keep the command ssh-keygen -R <host> as it is")
        }
        if text.contains("Host key verification failed") { return String(localized: "The server's key was not accepted.") }
        if text.contains("Permission denied") { return String(localized: "Login failed: wrong password, or the server did not accept your key.\n\(text)", comment: "%@ is what ssh printed") }
        if text.contains("Could not resolve hostname") { return String(localized: "The server name could not be found. Check the address, the network or the VPN.") }
        if text.contains("Connection refused") { return String(localized: "The server refused the connection: is SSH running on it, and is the port right?") }
        if text.contains("timed out") { return String(localized: "The server did not answer in time. Check the address, the network or the VPN.") }
        if text.contains("subsystem request failed") { return String(localized: "The server has SSH but no SFTP.") }
        if !text.isEmpty { return text }
        return status.map { String(localized: "The connection to the server ended: \($0)", comment: "%@ is a technical reason") }
            ?? String(localized: "The connection to the server ended.")
    }

    // MARK: Answers

    private func checkStatus(_ answer: (type: UInt8, payload: Data)) throws {
        guard answer.type == 101 else { throw RemoteError.unexpected("type \(answer.type)") }
        var r = Reader(answer.payload)
        let code = try r.uint32()
        if code == 0 { return }
        let message = (try? r.string()) ?? ""
        throw RemoteError.status(code, message)
    }

    private func handle(_ answer: (type: UInt8, payload: Data)) throws -> Data {
        if answer.type == 101 { try checkStatus(answer) }
        guard answer.type == 102 else { throw RemoteError.unexpected("type \(answer.type)") }
        var r = Reader(answer.payload)
        return try r.bytes()
    }

    private func attributes(_ answer: (type: UInt8, payload: Data)) throws -> RemoteAttributes {
        if answer.type == 101 { try checkStatus(answer) }
        guard answer.type == 105 else { throw RemoteError.unexpected("type \(answer.type)") }
        var r = Reader(answer.payload)
        return try r.attributes()
    }

    // MARK: Operations

    func realPath(_ path: String) throws -> String {
        let answer = try request(16) { $0.appendString(path.isEmpty ? "." : path) }
        if answer.type == 101 { try checkStatus(answer) }
        guard answer.type == 104 else { throw RemoteError.unexpected("type \(answer.type)") }
        var r = Reader(answer.payload)
        guard try r.uint32() >= 1 else { throw RemoteError.unexpected("empty realpath") }
        let real = try r.string()
        // The protocol wants the whole path. Anything else is no address on this server (#139).
        guard real.hasPrefix("/") else { throw RemoteError.unexpected("relative realpath") }
        return real
    }

    func stat(_ path: String) throws -> RemoteAttributes { try attributes(try request(17) { $0.appendString(path) }) }
    func lstat(_ path: String) throws -> RemoteAttributes { try attributes(try request(7) { $0.appendString(path) }) }

    /// `limit`: for a search, which must not read a folder of millions of names into memory.
    func list(_ path: String) throws -> [RemoteEntry] { try list(path, limit: .max) }

    func list(_ path: String, limit: Int) throws -> [RemoteEntry] {
        let h = try handle(try request(11) { $0.appendString(path) })
        defer { _ = try? request(4) { $0.appendBytes(h) } }
        var entries: [RemoteEntry] = []
        while true {
            let answer = try request(12) { $0.appendBytes(h) }
            if answer.type == 101 {
                var r = Reader(answer.payload)
                if try r.uint32() == 1 { break } // EOF
                try checkStatus(answer)
            }
            guard answer.type == 104 else { throw RemoteError.unexpected("type \(answer.type)") }
            var r = Reader(answer.payload)
            let count = try r.uint32()
            for _ in 0..<count {
                let name = try r.string()
                let long = try r.string()
                let attrs = try r.attributes()
                // A server's names are not trusted: "../x" or "a/b" would leave the folder on download.
                guard RemoteName.isSafe(name) else { continue }
                if entries.count >= limit { throw SearchListing.tooMany() }
                entries.append(RemoteEntry(name: name, longName: long, attributes: attrs))
            }
        }
        // Links are shown as what they point to, so a link to a folder opens like a folder; wasLink keeps them apart.
        let base = path.hasSuffix("/") ? path : path + "/"
        for i in entries.indices where entries[i].attributes.isSymlink {
            if let real = try? stat(base + entries[i].name) { entries[i] = entries[i].showingTarget(real) }
        }
        return entries
    }

    func makeDirectory(_ path: String) throws {
        try checkStatus(try request(14) { $0.appendString(path); $0.appendUInt32(0) })
    }

    func removeFile(_ path: String) throws { try checkStatus(try request(13) { $0.appendString(path) }) }
    func removeDirectory(_ path: String) throws { try checkStatus(try request(15) { $0.appendString(path) }) }

    func removeEmptyDirectory(_ path: String) throws { try removeDirectory(path) }

    /// Deletes a file, or a folder with everything in it.
    func removeRecursively(_ path: String) throws { try removeRecursively(path) { _ in } }
    func removalSteps(_ path: String, check: () throws -> Void) throws -> Int? { try countByListing(path, check: check) }

    func removeRecursively(_ path: String, step: (String) throws -> Void) throws {
        let attrs = try lstat(path)
        try step((path as NSString).lastPathComponent)
        if attrs.isDirectory {
            for entry in try list(path) {
                let child = path + "/" + entry.name
                // list() resolved links; delete the link itself, never what it points to. What the list calls a
                // file or a link is not asked about again: a server does not remove a folder as a file.
                let listed = entry.attributes
                let isPlain = listed.isSymlink || (listed.permissions.map { $0 & 0o170000 == 0o100000 } ?? false)
                if !isPlain, (try? lstat(child))?.isDirectory == true { try removeRecursively(child, step: step) } else {
                    try step(entry.name)
                    try removeFile(child)
                }
            }
            try removeDirectory(path)
        } else {
            try removeFile(path)
        }
    }

    func rename(_ from: String, to: String) throws {
        try checkStatus(try request(18) { $0.appendString(from); $0.appendString(to) })
    }

    func setPermissions(_ path: String, _ mode: UInt32) throws {
        try checkStatus(try request(9) {
            $0.appendString(path)
            $0.appendUInt32(0x4)
            $0.appendUInt32(mode)
        })
    }

    func setOwner(_ path: String, uid: UInt32, gid: UInt32) throws {
        try checkStatus(try request(9) {
            $0.appendString(path)
            $0.appendUInt32(0x2)
            $0.appendUInt32(uid)
            $0.appendUInt32(gid)
        })
    }

    func createEmptyFile(_ path: String) throws {
        // WRITE | CREAT | EXCL: fails when the name is taken.
        let h = try handle(try request(3) { $0.appendString(path); $0.appendUInt32(0x02 | 0x08 | 0x20); $0.appendUInt32(0) })
        try checkStatus(try request(4) { $0.appendBytes(h) })
    }

    // MARK: Transfers (several requests in flight, the way OpenSSH's sftp does it)

    private static let chunk = 32 * 1024
    private static let window = 32

    /// Downloads one file. `progress` gets the bytes done so far and returns false to stop.
    func download(_ remote: String, to local: URL, progress: (Int64) -> Bool) throws {
        let h = try handle(try request(3) { $0.appendString(remote); $0.appendUInt32(0x01); $0.appendUInt32(0) })
        defer { _ = try? request(4) { $0.appendBytes(h) } }
        // Zero is what virtual files (/proc, some gateways) say while they do have content: read those to the
        // end, like a file without a size (#165).
        let told = (try? attributes(try request(8) { $0.appendBytes(h) }))?.size
        let size = told == 0 ? nil : told
        FileManager.default.createFile(atPath: local.path, contents: nil)
        let out = try FileHandle(forWritingTo: local)
        defer { try? out.close() }

        var queue: [(id: Ticket, offset: UInt64, length: Int)] = []
        var next: UInt64 = 0
        var done: Int64 = 0
        var reachedEnd = false
        func issue(_ offset: UInt64, _ length: Int) throws {
            let id = try send(5) { $0.appendBytes(h); $0.appendUInt64(offset); $0.appendUInt32(UInt32(length)) }
            queue.append((id, offset, length))
        }
        while true {
            // Keep the window full while there is more to ask for.
            while !reachedEnd && queue.count < Self.window && (size == nil || next < size!) {
                try issue(next, Self.chunk)
                next += UInt64(Self.chunk)
                if size == nil { break } // unknown size: one at a time until the end
            }
            guard !queue.isEmpty else { break }
            let request = queue.removeFirst()
            let answer = try wait(request.id)
            if answer.type == 101 {
                var r = Reader(answer.payload)
                if try r.uint32() == 1 { reachedEnd = true; continue } // EOF
                try checkStatus(answer)
            }
            guard answer.type == 103 else { throw RemoteError.unexpected("type \(answer.type)") }
            var r = Reader(answer.payload)
            let data = try r.bytes()
            try out.seek(toOffset: request.offset)
            try out.write(contentsOf: data)
            done += Int64(data.count)
            if data.count < request.length && !data.isEmpty {
                // A short read: ask for the rest of that piece.
                try issue(request.offset + UInt64(data.count), request.length - data.count)
            } else if data.isEmpty {
                reachedEnd = true
            }
            if !progress(done) {
                // Collect what is still in flight so the session stays in step.
                for left in queue { _ = try? wait(left.id) }
                return
            }
        }
        try out.finishWriting()
    }

    /// Uploads one file. `progress` gets the bytes done so far and returns false to stop.
    func upload(_ local: URL, to remote: String, mode: UInt32 = 0o644, progress: (Int64) -> Bool) throws {
        let input = try FileHandle(forReadingFrom: local)
        defer { try? input.close() }
        // WRITE | CREAT | TRUNC, with the local file's permissions.
        let h = try handle(try request(3) {
            $0.appendString(remote)
            $0.appendUInt32(0x02 | 0x08 | 0x10)
            $0.appendUInt32(0x4)
            $0.appendUInt32(mode)
        })
        var closed = false
        defer { if !closed { _ = try? request(4) { $0.appendBytes(h) } } }
        var queue: [Ticket] = []
        var offset: UInt64 = 0
        var done: Int64 = 0
        var finished = false
        while true {
            while !finished && queue.count < Self.window {
                guard let data = try input.read(upToCount: Self.chunk), !data.isEmpty else { finished = true; break }
                let at = offset
                queue.append(try send(6) { $0.appendBytes(h); $0.appendUInt64(at); $0.appendBytes(data) })
                offset += UInt64(data.count)
                done += Int64(data.count)
            }
            guard !queue.isEmpty else { break }
            try checkStatus(try wait(queue.removeFirst()))
            if !progress(done - Int64(queue.count * Self.chunk)) {
                for left in queue { _ = try? wait(left) }
                return
            }
        }
        // A full disk or quota may be reported only here, and a move deletes the original next (#121).
        closed = true
        try checkStatus(try request(4) { $0.appendBytes(h) })
        // A server that will not say how big the file is gets the benefit of the doubt.
        if let there = (try? stat(remote))?.size, there != offset {
            throw RemoteError.status(4, String(localized: "The file did not arrive whole.", comment: "After an upload or a download: the sizes differ"))
        }
        _ = progress(done)
    }
}

/// Open sessions, one per server and account.
final class SFTPSessions: @unchecked Sendable {
    static let shared = SFTPSessions()
    private let lock = NSLock()
    private var clients: [String: SFTPClient] = [:]
    private var connecting: [String: NSLock] = [:]
    /// Saved servers by session key, so the password dialog can use the Keychain.
    private var serverIDs: [String: UUID] = [:]

    func register(_ target: RemoteTarget, serverID: UUID) {
        lock.withLock { serverIDs[target.key] = serverID }
    }

    /// The live session for this address, connecting first if needed. Blocks: never call on the main thread.
    func client(for url: URL) throws -> SFTPClient {
        guard let target = RemoteTarget(url) else { throw RemoteError.connection(String(localized: "Not an sftp:// address: \(url.absoluteString)")) }
        return try client(for: target)
    }

    func client(for target: RemoteTarget) throws -> SFTPClient {
        let key = target.key
        // One connection attempt per server at a time: two tabs must not ask for the password twice.
        let gate = lock.withLock { () -> NSLock in
            if let g = connecting[key] { return g }
            let g = NSLock()
            connecting[key] = g
            return g
        }
        gate.lock()
        defer { gate.unlock() }
        if let existing = lock.withLock({ clients[key] }), existing.isAlive { return existing }
        let id = lock.withLock { serverIDs[key] }
        let client = try SFTPClient(target: target, serverID: id)
        lock.withLock { clients[key] = client }
        return client
    }

    func isConnected(_ target: RemoteTarget) -> Bool {
        lock.withLock { clients[target.key] }?.isAlive ?? false
    }

    func disconnect(_ target: RemoteTarget) {
        let client = lock.withLock { clients.removeValue(forKey: target.key) }
        client?.close()
    }
}

// MARK: Wire format

private struct Reader {
    let data: Data
    var index: Data.Index

    init(_ data: Data) {
        self.data = data
        self.index = data.startIndex
    }

    mutating func uint32() throws -> UInt32 {
        guard data.endIndex - index >= 4 else { throw RemoteError.unexpected("short packet") }
        let value = data.readUInt32(at: index)
        index += 4
        return value
    }

    mutating func uint64() throws -> UInt64 {
        let high = UInt64(try uint32())
        let low = UInt64(try uint32())
        return high << 32 | low
    }

    mutating func bytes() throws -> Data {
        let count = Int(try uint32())
        guard data.endIndex - index >= count else { throw RemoteError.unexpected("short packet") }
        let value = data.subdata(in: index..<(index + count))
        index += count
        return value
    }

    mutating func string() throws -> String { String(decoding: try bytes(), as: UTF8.self) }

    mutating func attributes() throws -> RemoteAttributes {
        let flags = try uint32()
        var a = RemoteAttributes()
        if flags & 0x1 != 0 { a.size = try uint64() }
        if flags & 0x2 != 0 { a.uid = try uint32(); a.gid = try uint32() }
        if flags & 0x4 != 0 { a.permissions = try uint32() }
        if flags & 0x8 != 0 { a.accessTime = try uint32(); a.modifyTime = try uint32() }
        if flags & 0x8000_0000 != 0 {
            let count = try uint32()
            for _ in 0..<count { _ = try bytes(); _ = try bytes() }
        }
        return a
    }
}

extension Data {
    fileprivate func readUInt32(at i: Index) -> UInt32 {
        UInt32(self[i]) << 24 | UInt32(self[i + 1]) << 16 | UInt32(self[i + 2]) << 8 | UInt32(self[i + 3])
    }

    fileprivate mutating func appendUInt32(_ v: UInt32) {
        append(contentsOf: [UInt8(v >> 24 & 0xff), UInt8(v >> 16 & 0xff), UInt8(v >> 8 & 0xff), UInt8(v & 0xff)])
    }

    fileprivate mutating func appendUInt64(_ v: UInt64) {
        appendUInt32(UInt32(v >> 32))
        appendUInt32(UInt32(v & 0xffff_ffff))
    }

    fileprivate mutating func appendBytes(_ d: Data) {
        appendUInt32(UInt32(d.count))
        append(d)
    }

    fileprivate mutating func appendString(_ s: String) { appendBytes(Data(s.utf8)) }
}
