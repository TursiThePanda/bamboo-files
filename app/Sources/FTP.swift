import AppKit
import CryptoKit
import os

// FTP and FTPS through Bamboo's own small client: a control connection for commands, a passive
// data connection (EPSV, else PASV) for each listing or transfer. TLS can be explicit (AUTH TLS on
// port 21, the usual kind) or implicit (TLS from the first byte, port 990).
//
// Address: ftp://user@host[:port]/folder. The password is in the Keychain under the saved server;
// no user name means anonymous. Like SFTPClient this blocks: it runs on the copy queue's worker
// thread and in detached tasks, never on the main thread.

enum FTPSecurity: String, Codable, CaseIterable, Identifiable, Sendable {
    case plain, explicit, implicit
    var id: String { rawValue }
    var title: String {
        switch self {
        case .plain: return String(localized: "None (plain FTP)", comment: "FTP encryption: none")
        case .explicit: return String(localized: "TLS (explicit, AUTH TLS)")
        case .implicit: return String(localized: "TLS (implicit, port 990)")
        }
    }
}

/// How to reach one FTP server; from the saved server.
struct FTPConfig: Sendable {
    var security: FTPSecurity = .plain
    /// Accept a certificate macOS does not trust (a self-signed one on a home device).
    var trustAnyCertificate = false
    /// With trustAnyCertificate: the SHA-256 of the one certificate accepted (trust on first use).
    var pinnedCertificate: String?
    var serverID: UUID?
}

/// Asks for the password of an FTP login: `wrong` when one was sent and refused; `remember` is nil
/// when there is no saved server to keep it for, else the starting state of "Remember". Nil when
/// the person cancels.
typealias FTPPasswordAsker = @Sendable (_ target: RemoteTarget, _ wrong: Bool, _ remember: Bool?) -> (password: String, remember: Bool)?

enum FTPError: LocalizedError {
    case reply(Int, String)
    case connection(String)

    var errorDescription: String? {
        switch self {
        case .reply(let code, let text):
            switch code {
            case 530: return String(localized: "The server refused the login: the user name or password is wrong. (\(text))", comment: "%@ is the server's own reply text")
            case 550: return String(localized: "The server refused: \(text)", comment: "%@ is the server's own reply text")
            case 553: return String(localized: "The server does not allow this name: \(text)", comment: "%@ is the server's own reply text")
            default: return String(localized: "The server answered \(code): \(text)", comment: "FTP reply code, then the server's own reply text")
            }
        case .connection(let message): return message
        }
    }
}

// MARK: Sessions

final class FTPSessions: @unchecked Sendable {
    static let shared = FTPSessions()
    private let lock = NSLock()
    private var configs: [String: FTPConfig] = [:]
    private var clients: [String: FTPClient] = [:]
    /// One connection attempt per server at a time, without holding `lock` while it runs: a slow
    /// or dead server must not hold up the others (as in SFTPSessions).
    private var connecting: [String: NSLock] = [:]
    /// Passwords already read from the Keychain (or typed once), so a dropped connection can come back.
    private var passwords: [String: String] = [:]

    /// Servers whose password question was cancelled: not asked again (every listing, search step
    /// and sidebar click would raise the dialog anew) until the person connects or edits the server.
    private var declined: Set<String> = []
    private var asker: FTPPasswordAsker?

    /// How the app asks for a password: it shows a dialog, on the main thread. Without one a
    /// refused login is just an error.
    func setPasswordAsker(_ ask: FTPPasswordAsker?) { lock.withLock { asker = ask } }

    /// The certificate accepted at a first connection, for the next connections of this session.
    func pin(_ target: RemoteTarget, certificate: String) {
        lock.withLock { configs[target.key]?.pinnedCertificate = certificate }
    }

    /// `reset`: the connection, the remembered password and a cancelled question are dropped (the
    /// address, user, security or password changed). Without it only the settings are replaced: a
    /// new icon, color or name must not cost the person the connection or a typed password.
    func register(_ target: RemoteTarget, config: FTPConfig, reset: Bool = true) {
        lock.withLock {
            var config = config
            if !reset, config.pinnedCertificate == nil { config.pinnedCertificate = configs[target.key]?.pinnedCertificate }
            configs[target.key] = config
            if reset {
                clients[target.key] = nil
                passwords[target.key] = nil
                declined.remove(target.key)
            }
        }
    }

    /// The person asked to connect: ask again even if an earlier question was cancelled.
    func allowPasswordQuestion(_ target: RemoteTarget) {
        _ = lock.withLock { declined.remove(target.key) }
    }

    func client(for url: URL) throws -> FTPClient {
        guard let target = RemoteTarget(url) else { throw FTPError.connection(String(localized: "Not an ftp:// address")) }
        let key = target.key
        let gate = lock.withLock { () -> NSLock in
            if let g = connecting[key] { return g }
            let g = NSLock()
            connecting[key] = g
            return g
        }
        // One question at a time: a second tab waits here and then finds the answer.
        gate.lock()
        defer { gate.unlock() }
        // isAlive may send NOOP: asked outside the pool's lock.
        if let c = lock.withLock({ clients[key] }), c.isAlive { return c }
        if lock.withLock({ declined.contains(key) }) {
            throw FTPError.connection(String(localized: "No password was entered for this server. Connect to it again to be asked."))
        }
        var (config, pass) = lock.withLock { (configs[key] ?? FTPConfig(), password(target)) }
        // A typed password goes into the Keychain only once the server has accepted it.
        var pendingRemember: Bool?
        while true {
            do {
                let c = try FTPClient(target: target, config: config, password: pass)
                if pendingRemember == true, let id = config.serverID, let pass { _ = Keychain.set(pass, for: id) }
                lock.withLock { clients[key] = c; if let pass { passwords[key] = pass } }
                return c
            } catch let error as FTPError {
                // Anonymous FTP has nobody to ask.
                guard case .reply(530, _) = error, !(target.user ?? "").isEmpty,
                      let ask = lock.withLock({ asker }) else { throw error }
                guard let answer = ask(target, pass != nil, config.serverID.map { pendingRemember ?? Askpass.hasSavedPassword($0) }) else {
                    lock.withLock { _ = declined.insert(key) }
                    throw error
                }
                pendingRemember = answer.remember
                pass = answer.password
            }
        }
    }

    /// The saved password, read once. Call with the lock held.
    private func password(_ target: RemoteTarget) -> String? {
        if let p = passwords[target.key] { return p }
        let p = configs[target.key]?.serverID.flatMap(Keychain.get)
        passwords[target.key] = p
        return p
    }

    func isConnected(_ target: RemoteTarget) -> Bool {
        lock.withLock { clients[target.key] }?.looksOpen ?? false
    }

    func disconnect(_ target: RemoteTarget) {
        let c = lock.withLock { () -> FTPClient? in
            passwords[target.key] = nil
            declined.remove(target.key)
            return clients.removeValue(forKey: target.key)
        }
        c?.hangUp()
    }
}

// MARK: Socket

/// One TCP connection, optionally TLS, read and written with a timeout. CFStream can start TLS on a
/// connection that is already open, which explicit FTPS needs after AUTH TLS.
private final class FTPSocket {
    private let input: InputStream
    private let output: OutputStream
    private let host: String
    var timeout: TimeInterval = 30
    /// A data connection to a server with a pinned certificate: checked before the first byte
    /// is read or written, so nothing goes to or comes from anyone else.
    var expectedCertificate: String?
    private var certificateChecked = false

    init(host: String, port: Int, tls: Bool, trustAny: Bool) throws {
        self.host = host
        var i: InputStream?
        var o: OutputStream?
        Stream.getStreamsToHost(withName: host, port: port, inputStream: &i, outputStream: &o)
        guard let i, let o else { throw FTPError.connection(String(localized: "Could not reach \(host):\(port).")) }
        input = i
        output = o
        if tls { startTLS(trustAny: trustAny) }
        input.open()
        output.open()
        let deadline = Date().addingTimeInterval(timeout)
        while output.streamStatus == .opening || input.streamStatus == .opening {
            if Date() > deadline { close(); throw FTPError.connection(String(localized: "\(host):\(port) did not answer.")) }
            usleep(2000)
        }
        if let error = output.streamError ?? input.streamError {
            close()
            throw FTPError.connection(String(localized: "Could not connect to \(host):\(port): \(error.localizedDescription)"))
        }
    }

    func startTLS(trustAny: Bool) {
        var settings: [String: Any] = [kCFStreamSSLPeerName as String: host]
        if trustAny { settings[kCFStreamSSLValidatesCertificateChain as String] = false }
        let key = Stream.PropertyKey(kCFStreamPropertySSLSettings as String)
        input.setProperty(settings, forKey: key)
        output.setProperty(settings, forKey: key)
    }

    /// The SHA-256 of the certificate the server presented, as hex; nil before the handshake.
    func peerCertificateSHA256() -> String? {
        let key = Stream.PropertyKey(kCFStreamPropertySSLPeerTrust as String)
        guard let value = input.property(forKey: key) ?? output.property(forKey: key),
              CFGetTypeID(value as CFTypeRef) == SecTrustGetTypeID() else { return nil }
        let trust = value as! SecTrust
        guard let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first else { return nil }
        let der = SecCertificateCopyData(leaf) as Data
        return SHA256.hash(data: der).map { String(format: "%02X", $0) }.joined()
    }

    private func checkCertificate() throws {
        guard let expected = expectedCertificate, !certificateChecked else { return }
        certificateChecked = true
        guard peerCertificateSHA256() == expected else {
            close()
            throw FTPError.connection(FTPClient.certificateChanged(host))
        }
    }

    /// Waits until TLS is set up. A transfer that sends nothing (an empty file) would otherwise
    /// close the connection before the handshake, and the server waits for it for good.
    func waitUntilWritable() throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !output.hasSpaceAvailable {
            if output.streamStatus == .error || output.streamStatus == .closed {
                throw FTPError.connection(output.streamError.map(Self.describe) ?? String(localized: "The connection broke."))
            }
            if Date() > deadline { throw FTPError.connection(String(localized: "The TLS handshake on the data connection did not finish.")) }
            usleep(1000)
        }
    }

    var isOpen: Bool {
        input.streamStatus == .open && output.streamStatus == .open
    }

    /// Reads what is there (waiting up to the timeout). 0 means the other side closed.
    func read(_ buffer: UnsafeMutablePointer<UInt8>, max: Int) throws -> Int {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if input.hasBytesAvailable {
                try checkCertificate()
                let n = input.read(buffer, maxLength: max)
                if n < 0 { throw FTPError.connection(input.streamError.map(Self.describe) ?? String(localized: "The connection broke.")) }
                return n
            }
            switch input.streamStatus {
            case .atEnd, .closed: return 0
            case .error: throw FTPError.connection(input.streamError.map(Self.describe) ?? String(localized: "The connection broke."))
            default: break
            }
            if Date() > deadline { throw FTPError.connection(String(localized: "The server stopped answering.")) }
            usleep(1000)
        }
    }

    func write(_ data: Data) throws {
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            var offset = 0
            let deadline = Date().addingTimeInterval(timeout)
            while offset < data.count {
                if output.hasSpaceAvailable {
                    try checkCertificate()
                    let n = output.write(base + offset, maxLength: data.count - offset)
                    if n < 0 { throw FTPError.connection(output.streamError.map(Self.describe) ?? String(localized: "The connection broke.")) }
                    offset += n
                    continue
                }
                if output.streamStatus == .error || output.streamStatus == .closed {
                    throw FTPError.connection(output.streamError.map(Self.describe) ?? String(localized: "The connection broke."))
                }
                if Date() > deadline { throw FTPError.connection(String(localized: "The server stopped taking data.")) }
                usleep(1000)
            }
        }
    }

    func close() {
        input.close()
        output.close()
    }

    private static func describe(_ error: Error) -> String {
        let ns = error as NSError
        // errSSL* codes: the certificate is not trusted.
        if ns.domain == NSOSStatusErrorDomain, (-9849 ... -9800).contains(ns.code) || ns.code == -9813 || ns.code == -9807 {
            return String(localized: "The server's certificate is not trusted (\(ns.code)). If it is a self-signed certificate on your own device, edit the server and allow it.", comment: "The number is an error code")
        }
        return error.localizedDescription
    }
}

// MARK: Client

final class FTPClient: @unchecked Sendable, RemoteClient {
    let target: RemoteTarget
    private let config: FTPConfig
    /// The certificate this server must present, once known (trust on first use).
    private var pinned: String?
    private let password: String?
    private var control: FTPSocket?
    private var pending = Data()
    private var features: Set<String> = []
    private var protectedData = false
    private let lock = NSRecursiveLock()
    /// The names of folders listed for `isPresent`, for a short while: a merge asks for each of its
    /// files, and one whole listing for each of thousands took hours (#79).
    private let known = OSAllocatedUnfairLock(initialState: [String: (names: Set<String>, until: Date)]())
    private let refusesDashA = OSAllocatedUnfairLock(initialState: false)
    private var lastUse = Date()
    /// The open sockets, kept apart from `lock` so that `abort()` can close them while a call that
    /// holds `lock` waits on one of them.
    private let liveLock = NSLock()
    private var live: [ObjectIdentifier: FTPSocket] = [:]

    var hasPermissions: Bool { true }

    init(target: RemoteTarget, config: FTPConfig, password: String?) throws {
        self.target = target
        self.config = config
        self.pinned = config.pinnedCertificate
        self.password = password
        try connect()
    }

    /// Open, and checked with NOOP when it has been quiet for a while (servers drop idle sessions).
    var isAlive: Bool {
        // Busy with a listing or a transfer right now: it is alive, and waiting for the lock
        // would hold up every new request until that finishes.
        guard lock.try() else { return true }
        defer { lock.unlock() }
        guard let control, control.isOpen else { return false }
        if Date().timeIntervalSince(lastUse) < 30 { return true }
        return (try? send("NOOP"))?.code == 200
    }

    /// As far as is known without asking the server, so it can be asked on the main thread (#109). A
    /// connection that died in silence counts as open; the next request finds out and opens a new one.
    var looksOpen: Bool {
        guard lock.try() else { return true }
        defer { lock.unlock() }
        return control?.isOpen ?? false
    }

    /// Ends the connection at once and from any thread: with a word to the server when it is idle, and
    /// under a listing or a transfer without waiting for it, which is when one disconnects.
    func hangUp() {
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            guard lock.try() else { abort(); return }
            defer { lock.unlock() }
            control?.timeout = 2
            if let control { _ = try? control.write(Data("QUIT\r\n".utf8)); control.close(); untrack(control) }
            control = nil
        }
    }

    func close() {
        lock.withLock {
            if let control { _ = try? control.write(Data("QUIT\r\n".utf8)); control.close(); untrack(control) }
            control = nil
        }
    }

    /// Closes every socket of this client at once, from any thread, without waiting for a call in
    /// progress (close() would wait for it). That call then fails. For a search connection that is
    /// given up on. A socket that is still connecting is not in the list yet and cannot be reached:
    /// it ends by its own limit (30 s).
    func abort() {
        let sockets = liveLock.withLock { Array(live.values) }
        for s in sockets { s.close() }
    }

    private func track(_ socket: FTPSocket) { liveLock.withLock { live[ObjectIdentifier(socket)] = socket } }
    private func untrack(_ socket: FTPSocket) { _ = liveLock.withLock { live.removeValue(forKey: ObjectIdentifier(socket)) } }

    private var tls: Bool { config.security != .plain }

    private func connect() throws {
        let port = target.port ?? (config.security == .implicit ? 990 : 21)
        let socket = try FTPSocket(host: target.host, port: port, tls: config.security == .implicit,
                                   trustAny: config.trustAnyCertificate)
        control = socket
        track(socket)
        pending = Data()
        let hello = try reply()
        guard hello.code == 220 else { throw FTPError.reply(hello.code, hello.text) }
        if config.security == .implicit { try checkCertificate(socket) }
        if config.security == .explicit {
            let r = try send("AUTH TLS")
            guard r.code == 234 else { throw FTPError.connection(String(localized: "The server does not offer TLS (\(r.code) \(r.text)). Edit the server and choose plain FTP.")) }
            // Anything already read came before TLS, so anyone on the way could have written it.
            guard pending.isEmpty else { close(); throw FTPError.connection(String(localized: "The server sent data before TLS started.")) }
            socket.startTLS(trustAny: config.trustAnyCertificate)
            try socket.waitUntilWritable()
            try checkCertificate(socket)
        }
        let user = (target.user ?? "").isEmpty ? "anonymous" : target.user!
        var r = try send("USER \(user)")
        if r.code == 331 {
            let pass = password ?? ((target.user ?? "").isEmpty ? "bamboo@" : "")
            r = try send("PASS \(pass)")
        }
        guard r.code == 230 || r.code == 202 else {
            close()
            throw FTPError.reply(r.code == 332 ? 530 : r.code, r.text)
        }
        if tls {
            _ = try send("PBSZ 0")
            protectedData = (try send("PROT P")).code == 200
            // TLS was asked for: files must not then travel in clear without a word.
            guard protectedData else {
                close()
                throw FTPError.connection(String(localized: "The server encrypts the login but not file transfers (it refused PROT P)."))
            }
        }
        let feat = try send("FEAT")
        if feat.code == 211 {
            features = Set(feat.lines.dropFirst().map { $0.trimmingCharacters(in: .whitespaces).uppercased() })
        }
        if features.contains(where: { $0.hasPrefix("UTF8") }) { _ = try? send("OPTS UTF8 ON") }
        // Ask for every fact the server knows (permissions and owner are often off by default):
        // "MLST type*;perm*;size*;modify*;unix.mode;unix.uid;" -> "OPTS MLST type;perm;size;...".
        if let mlst = features.first(where: { $0.hasPrefix("MLST ") }) {
            let facts = mlst.dropFirst(5).replacingOccurrences(of: "*", with: "")
            if !facts.isEmpty { _ = try? send("OPTS MLST \(facts)") }
        }
        _ = try send("TYPE I")
    }

    private var hasMLSD: Bool { features.contains { $0.hasPrefix("MLST") } }

    // MARK: Control channel

    private struct Reply {
        let code: Int
        let lines: [String]
        var text: String { lines.last.map { String($0.dropFirst(4)) } ?? "" }
    }

    private func readLine() throws -> String {
        guard let control else { throw FTPError.connection(String(localized: "Not connected.")) }
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            if let nl = pending.firstIndex(of: 0x0A) {
                var line = pending[pending.startIndex..<nl]
                if line.last == 0x0D { line = line.dropLast() }
                pending = Data(pending[(nl + 1)...])
                return String(decoding: line, as: UTF8.self)
            }
            // A reply line is short; one without an end in 64 KB is a broken or hostile server.
            if pending.count > 65_536 { close(); throw FTPError.connection(String(localized: "The server sent a line that never ends.")) }
            let n = try buffer.withUnsafeMutableBufferPointer { try control.read($0.baseAddress!, max: $0.count) }
            if n == 0 { untrack(control); self.control = nil; throw FTPError.connection(String(localized: "The server closed the connection.")) }
            pending.append(buffer, count: n)
        }
    }

    /// One reply, including a multi-line one ("211-Features:" ... "211 End").
    private func reply() throws -> Reply {
        let first = try readLine()
        guard first.count >= 3, let code = Int(first.prefix(3)) else { throw FTPError.connection(String(localized: "Unexpected answer: \(first)")) }
        var lines = [first]
        if first.dropFirst(3).first == "-" {
            let end = String(first.prefix(3)) + " "
            while true {
                let line = try readLine()
                lines.append(line)
                if line.hasPrefix(end) { break }
                if lines.count > 10_000 { close(); throw FTPError.connection(String(localized: "The server's answer does not end.")) }
            }
        }
        return Reply(code: code, lines: lines)
    }

    @discardableResult
    private func send(_ command: String) throws -> Reply {
        guard let control else { throw FTPError.connection(String(localized: "Not connected.")) }
        // A line break in a file name would end this command and start another one.
        guard !command.contains("\r"), !command.contains("\n") else {
            throw FTPError.connection(String(localized: "FTP cannot handle a name with a line break in it."))
        }
        lastUse = Date()
        // Kept, a connection that is over counted as alive for half a minute more (#63).
        func drop() {
            control.close()
            untrack(control)
            if self.control === control { self.control = nil }
        }
        do {
            try control.write(Data((command + "\r\n").utf8))
            let r = try reply()
            lastUse = Date()
            // "Idle too long, closing": the answer waited here since the server hung up.
            if r.code == 421 { drop() }
            return r
        } catch {
            // The server hung up, or an answer is missing and the next one would be taken for it.
            drop()
            throw error
        }
    }

    /// A connection that can take a command. The caller may have held this client through a transfer
    /// that took longer than the server lets a quiet connection live (a folder with a long file in
    /// it, #63), so after a pause it is asked first, and opened again when it is gone.
    private func ready() throws {
        if control != nil, Date().timeIntervalSince(lastUse) > 5 { _ = try? send("NOOP") }
        if control == nil { try connect() }
    }

    /// The same as `expect`, for the first command of an operation.
    @discardableResult
    private func begin(_ command: String, _ ok: Set<Int>) throws -> Reply {
        try ready()
        return try expect(command, ok)
    }

    /// A command that must answer with one of `ok`.
    @discardableResult
    private func expect(_ command: String, _ ok: Set<Int>) throws -> Reply {
        let r = try send(command)
        guard ok.contains(r.code) else { throw FTPError.reply(r.code, r.text) }
        return r
    }

    // MARK: Data channel

    /// The port in the text of a 227 answer: the last two of its six numbers. Each is one byte; larger
    /// ones ended the app when they were put together (#182).
    static func passivePort(_ text: String) -> Int? {
        let numbers = text.split(whereSeparator: { !$0.isNumber }).suffix(6).compactMap { UInt8($0) }
        return numbers.count == 6 ? Int(numbers[4]) * 256 + Int(numbers[5]) : nil
    }

    private func openData() throws -> FTPSocket {
        var port: Int?
        if let r = try? send("EPSV"), r.code == 229,
           let open = r.text.firstIndex(of: "("), let close = r.text.lastIndex(of: ")"), open < close {
            // "Entering Extended Passive Mode (|||6446|)"
            let inner = r.text[r.text.index(after: open)..<close]
            port = UInt16(inner.split(separator: "|").first ?? "").map(Int.init)
        }
        if port == nil {
            let r = try expect("PASV", [227])
            // "Entering Passive Mode (192,168,1,2,25,46)": the address is ignored (it is often a
            // private one behind NAT), the server's own name is used.
            port = Self.passivePort(r.text)
            guard port != nil else { throw FTPError.connection(String(localized: "Unexpected passive answer: \(r.text)")) }
        }
        guard let port else { throw FTPError.connection(String(localized: "The server gave no data port.")) }
        let socket = try FTPSocket(host: target.host, port: port, tls: tls && protectedData, trustAny: config.trustAnyCertificate)
        if config.trustAnyCertificate && tls && protectedData { socket.expectedCertificate = pinned }
        return socket
    }

    /// With "accept a self-signed certificate": the first connection shows the certificate's
    /// fingerprint and remembers it once the person accepts it; after that only that
    /// certificate is accepted, as ssh does with host keys. Runs before the user name and
    /// password are sent.
    private func checkCertificate(_ socket: FTPSocket) throws {
        guard config.trustAnyCertificate else { return }
        guard let fingerprint = socket.peerCertificateSHA256() else {
            socket.close()
            throw FTPError.connection(String(localized: "The server’s certificate could not be read."))
        }
        if let pinned {
            guard fingerprint == pinned else {
                socket.close()
                throw FTPError.connection(Self.certificateChanged(target.host))
            }
            return
        }
        let host = target.host, display = target.display
        let accepted = Self.onMain { Self.askToTrust(display, fingerprint: fingerprint) }
        guard accepted else {
            socket.close()
            throw FTPError.connection(String(localized: "The certificate of \(host) was not accepted.", comment: "%@ is a server name"))
        }
        pinned = fingerprint
        FTPSessions.shared.pin(target, certificate: fingerprint)
        if let id = config.serverID {
            Self.onMain { ServerStore.shared.pinCertificate(fingerprint, for: id) }
        }
    }

    static func certificateChanged(_ host: String) -> String {
        String(localized: "The certificate of \(host) is not the one you accepted at the first connection. Someone may be listening in on the connection. If the server really has a new certificate, edit the server and turn “Accept a self-signed certificate” off and on again.", comment: "%@ is a server name")
    }

    private static func onMain<T: Sendable>(_ work: @MainActor @Sendable () -> T) -> T {
        if Thread.isMainThread { return MainActor.assumeIsolated(work) }
        return DispatchQueue.main.sync { MainActor.assumeIsolated(work) }
    }

    @MainActor
    private static func askToTrust(_ display: String, fingerprint: String) -> Bool {
        // Pairs of hex digits, as servers and browsers show them.
        let pairs = stride(from: 0, to: fingerprint.count, by: 2).map { i -> String in
            let start = fingerprint.index(fingerprint.startIndex, offsetBy: i)
            return String(fingerprint[start..<fingerprint.index(start, offsetBy: 2)])
        }
        let alert = NSAlert()
        alert.messageText = String(localized: "First connection to \(display)", comment: "%@ is user@host")
        alert.informativeText = String(localized: """
            The server’s certificate is not trusted by macOS, so its identity cannot be checked yet. \
            If it is your own device, compare this fingerprint with the one it shows. \
            Bamboo Files remembers the certificate and refuses to connect if it ever changes.

            SHA-256: \(pairs.joined(separator: ":"))
            """, comment: "%@ is the certificate's SHA-256 fingerprint")
        alert.addButton(withTitle: String(localized: "Connect"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        // No default button: Return must not accept a certificate nobody compared.
        alert.assignKeys(returnButton: nil, cancel: 1)
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Runs `command` with a data connection. When `body` throws or the transfer is stopped the
    /// control connection is closed too, so the next call starts clean instead of reading the
    /// answers of an aborted transfer.
    private func withData(_ command: String, _ body: (FTPSocket) throws -> Bool) throws {
        _ = try lock.withLock {
            try ready()
            let data = try openData()
            track(data)
            // Closed here too: when send() fails (after abort() it usually does) the socket is not left open.
            defer { data.close(); untrack(data) }
            let start = try send(command)
            guard start.code == 150 || start.code == 125 else { data.close(); throw FTPError.reply(start.code, start.text) }
            let finished: Bool
            do {
                if tls && protectedData { try data.waitUntilWritable() }
                finished = try body(data)
            } catch { data.close(); close(); throw error }
            data.close()
            guard finished else { close(); return }
            let done = try reply()
            guard done.code == 226 || done.code == 250 else { throw FTPError.reply(done.code, done.text) }
        }
    }

    private func readAll(_ command: String, limit: Int = .max) throws -> Data {
        var all = Data()
        try withData(command) { data in
            var buffer = [UInt8](repeating: 0, count: 65536)
            while true {
                let n = try buffer.withUnsafeMutableBufferPointer { try data.read($0.baseAddress!, max: $0.count) }
                if n == 0 { return true }
                all.append(buffer, count: n)
                if all.count > limit { throw SearchListing.tooMany() }
            }
        }
        return all
    }

    // MARK: RemoteClient

    /// `limit`: for a search, see SearchListing.
    func list(_ path: String) throws -> [RemoteEntry] { try list(path, limit: .max) }

    func list(_ path: String, limit: Int) throws -> [RemoteEntry] {
        let dir = path.isEmpty ? "/" : path
        if hasMLSD {
            let text = String(decoding: try readAll("MLSD \(dir)", limit: limit), as: UTF8.self)
            return text.split(whereSeparator: \.isNewline).compactMap { FTPListing.machine(String($0)) }
        }
        // -a shows hidden files on Unix servers; some servers take it for a file name and refuse.
        var raw = Data()
        var plain = refusesDashA.withLock { $0 }
        if !plain { do { raw = try readAll("LIST -a \(dir)", limit: limit) } catch FTPError.reply { plain = true } }
        if plain {
            raw = try readAll("LIST \(dir)", limit: limit)
            refusesDashA.withLock { $0 = true }
        }
        let text = String(decoding: raw, as: UTF8.self)
        return text.split(whereSeparator: \.isNewline).compactMap { FTPListing.unix(String($0)) }
    }

    func stat(_ path: String) throws -> RemoteAttributes {
        let clean = path.isEmpty ? "/" : path
        if clean == "/" { return RemoteAttributes(permissions: 0o040755) }
        if hasMLSD {
            let r = try lock.withLock { () -> Reply in
                try ready()
                return try send("MLST \(clean)")
            }
            if r.code == 250, r.lines.count >= 2, let entry = FTPListing.machine(r.lines[1].trimmingCharacters(in: .whitespaces), isPath: true) {
                return entry.attributes
            }
            throw FTPError.reply(r.code == 250 ? 550 : r.code, r.text)
        }
        let parent = (clean as NSString).deletingLastPathComponent
        let name = (clean as NSString).lastPathComponent
        guard let entry = try list(parent.isEmpty ? "/" : parent).first(where: { $0.name == name }) else {
            throw FTPError.reply(550, String(localized: "\(name): no such file or folder", comment: "%@ is a file name"))
        }
        return entry.attributes
    }

    /// The size of a file where `stat` would have to list the whole folder: a merge checks each file that
    /// arrived (#79). Nil when the server does not say it, and for a folder.
    func quickSize(_ path: String) -> Int64? {
        guard !hasMLSD else { return nil }
        return try? lock.withLock { () -> Int64? in
            try ready()
            let r = try send("SIZE \(path)")
            guard r.code == 213, let n = r.text.split(separator: " ").last.flatMap({ Int64($0) }) else { return nil }
            return try (200..<300).contains(send("CWD \(path)").code) ? nil : n
        }
    }

    private static func place(_ path: String) -> (folder: String, name: String) {
        let folder = (path as NSString).deletingLastPathComponent
        return (folder.isEmpty ? "/" : folder, (path as NSString).lastPathComponent)
    }
    /// Something is under this name since a moment ago. It may be half there only, which counts too.
    private func nowThere(_ path: String) {
        let (folder, name) = Self.place(path)
        known.withLock { _ = $0[folder]?.names.insert(name) }
    }
    /// Something went, or it is not known what an operation did: asked anew next time.
    private func forget(_ paths: String...) {
        known.withLock { known in
            for path in paths {
                known[Self.place(path).folder] = nil
                known = known.filter { $0.key != path && !$0.key.hasPrefix(path + "/") }
            }
        }
    }

    func isPresent(_ path: String) throws -> Bool {
        let clean = path.isEmpty ? "/" : path
        if clean == "/" { return true }
        if hasMLSD {
            do { _ = try stat(clean); return true } catch FTPError.reply(500..<600, let text) {
                // Most servers say so in the words of the system; then no listing is needed.
                if text.lowercased().contains("no such file") { return false }
            }
        } else {
            // A yes to either of these is certain, a no is not.
            for command in ["SIZE \(clean)", "CWD \(clean)"] {
                let r = try lock.withLock { () -> Reply in try ready(); return try send(command) }
                if (200..<300).contains(r.code) { return true }
            }
        }
        // A 550 says "no such file" and "not allowed" alike, so the listing of the folder decides.
        // One that was read a moment ago will do: the server has just been asked for the name itself,
        // and what this connection put there since is in it.
        let (parent, name) = Self.place(clean)
        if let hit = known.withLock({ $0[parent] }), Date() < hit.until { return hit.names.contains(name) }
        let began = Date()
        let names = Set(try list(parent).map(\.name))
        // Worth ten times what the listing took, and never long.
        let keep = min(30, max(2, Date().timeIntervalSince(began) * 10))
        known.withLock {
            $0 = $0.filter { $0.value.until > Date() }
            $0[parent] = (names, Date().addingTimeInterval(keep))
        }
        return names.contains(name)
    }

    func makeDirectory(_ path: String) throws {
        nowThere(path)
        _ = try lock.withLock { try begin("MKD \(path)", [257, 250]) }
    }

    func createEmptyFile(_ path: String) throws {
        nowThere(path)
        try withData("STOR \(path)") { _ in true }
    }

    func removeRecursively(_ path: String) throws { try removeRecursively(path) { _ in } }
    func removalSteps(_ path: String, check: () throws -> Void) throws -> Int? { try countByListing(path, check: check) }

    func removeRecursively(_ path: String, step: (String) throws -> Void) throws {
        defer { forget(path) }
        try step((path as NSString).lastPathComponent)
        if try stat(path).isDirectory {
            // Some servers list a link to a folder as a folder, and going into it would empty the folder it
            // points to. DELE takes a link away and refuses a real folder (#113).
            do {
                _ = try lock.withLock { try begin("DELE \(path)", [250]) }
                return
            } catch FTPError.reply {}
            for entry in try list(path) where entry.name != "." && entry.name != ".." {
                let child = (path as NSString).appendingPathComponent(entry.name)
                guard !entry.attributes.isRealFolder, entry.attributes.permissions != nil else { try removeRecursively(child, step: step); continue }
                // The list says it is a file or a link: no need to ask again, and DELE refuses a folder.
                defer { forget(child) }
                try step(entry.name)
                _ = try lock.withLock { try begin("DELE \(child)", [250]) }
            }
            _ = try lock.withLock { try begin("RMD \(path)", [250, 257]) }
        } else {
            _ = try lock.withLock { try begin("DELE \(path)", [250]) }
        }
    }

    func removeEmptyDirectory(_ path: String) throws {
        // RMD refuses a folder with anything in it.
        defer { forget(path) }
        _ = try lock.withLock { try begin("RMD \(path)", [250, 257]) }
    }

    func rename(_ from: String, to: String) throws {
        do {
            _ = try lock.withLock {
                try begin("RNFR \(from)", [350])
                try expect("RNTO \(to)", [250])
            }
        } catch {
            forget(from, to)
            throw error
        }
        // Every upload ends with a rename: the folder must not be listed anew for each file of a merge.
        known.withLock { known in
            known = known.filter { entry in ![from, to].contains { entry.key == $0 || entry.key.hasPrefix($0 + "/") } }
            let (old, new) = (Self.place(from), Self.place(to))
            known[old.folder]?.names.remove(old.name)
            known[new.folder]?.names.insert(new.name)
        }
    }

    func setPermissions(_ path: String, _ mode: UInt32) throws {
        _ = try lock.withLock { try begin("SITE CHMOD \(String(mode & 0o7777, radix: 8)) \(path)", [200, 250]) }
    }

    /// Transfers run on a connection of their own, so browsing goes on while a file copies.
    private func transferClient() throws -> FTPClient {
        // With the certificate accepted on this connection: `config` is older than the answer, and
        // without it every transfer would ask about the certificate again (#84).
        var config = config
        config.pinnedCertificate = pinned
        return try FTPClient(target: target, config: config, password: password)
    }

    /// A connection for a search only, outside the shared one: panels and transfers are never held
    /// up by a search. A server that refuses it (421, too many connections) throws ConnectionRefused.
    func searchClient() throws -> FTPClient {
        do { return try transferClient() } catch FTPError.reply(421, let text) { throw RemoteSearch.ConnectionRefused(message: text) }
    }

    func download(_ remote: String, to local: URL, progress: (Int64) -> Bool) throws {
        let c = try transferClient()
        defer { c.close() }
        FileManager.default.createFile(atPath: local.path, contents: nil)
        let handle = try FileHandle(forWritingTo: local)
        defer { try? handle.close() }
        var done: Int64 = 0
        var stopped = false
        try c.withData("RETR \(remote)") { data in
            var buffer = [UInt8](repeating: 0, count: 262_144)
            while true {
                let n = try buffer.withUnsafeMutableBufferPointer { try data.read($0.baseAddress!, max: $0.count) }
                if n == 0 { return true }
                try handle.write(contentsOf: buffer[0..<n])
                done += Int64(n)
                if !progress(done) { stopped = true; return false }
            }
        }
        if !stopped { try handle.finishWriting() }
        _ = progress(done)
    }

    func upload(_ local: URL, to remote: String, mode: UInt32, progress: (Int64) -> Bool) throws {
        nowThere(remote)
        var whole = false
        defer { if !whole { forget(remote) } }
        let c = try transferClient()
        defer { c.close() }
        let handle = try FileHandle(forReadingFrom: local)
        defer { try? handle.close() }
        var done: Int64 = 0
        try c.withData("STOR \(remote)") { data in
            while let chunk = try handle.read(upToCount: 262_144), !chunk.isEmpty {
                try data.write(chunk)
                done += Int64(chunk.count)
                if !progress(done) { return false }
            }
            return true
        }
        _ = progress(done)
        whole = true
        // Keep the permissions where the server allows it; many do not, which is fine.
        if mode != 0 { _ = try? c.lock.withLock { try c.send("SITE CHMOD \(String(mode & 0o777, radix: 8)) \(remote)") } }
    }
}

/// The listing of a search on a connection of its own, opened at the first call. When the search
/// gives up on a listing (`abandon`) the connection is aborted at once, as it may sit in a
/// command that never answers and holds its client's lock; the next call opens a new one.
final class FTPSearchConnection: @unchecked Sendable {
    private let owner: FTPClient
    /// Guards `current` and `generation` only; never held while connecting or listing, so that
    /// `abandon` and `close` never wait for a server that says nothing.
    private let lock = NSLock()
    private var current: FTPClient?
    /// Counts the abandon and close calls: a connection finished after one is not kept.
    private var generation = 0

    init(owner: FTPClient) { self.owner = owner }

    func list(_ path: String) throws -> [RemoteEntry] {
        let (known, began) = lock.withLock { (current, generation) }
        let client: FTPClient
        if let known { client = known } else {
            client = try owner.searchClient()
            let kept = lock.withLock { () -> Bool in
                guard generation == began else { return false }
                current = client
                return true
            }
            if !kept { client.close(); throw FTPError.connection(String(localized: "Not connected.")) }
        }
        do { return try client.list(path, limit: SearchListing.maxBytes) } catch {
            // The connection is gone, or the server says it is closing it (421, 425, 426): the next
            // call (Continue) opens a new one instead of reusing a dead one.
            if Self.endsConnection(error) {
                let dropped = lock.withLock { () -> Bool in
                    guard current === client else { return false }
                    current = nil
                    return true
                }
                if dropped { client.close() }
            }
            throw error
        }
    }

    private static func endsConnection(_ error: Error) -> Bool {
        switch error {
        case FTPError.connection: return true
        case FTPError.reply(let code, _): return [421, 425, 426].contains(code)
        default: return false
        }
    }

    func abandon() {
        let old = lock.withLock { () -> FTPClient? in generation += 1; defer { current = nil }; return current }
        old?.abort()
    }

    /// When the search is over, whatever way.
    func close() {
        let old = lock.withLock { () -> FTPClient? in generation += 1; defer { current = nil }; return current }
        old?.close()
    }
}

// MARK: Listings

enum FTPListing {
    /// One MLSD/MLST line: "type=file;size=12;modify=20261205101500;UNIX.mode=0644; name".
    /// `isPath`: an MLST answer, whose name is the full path asked about; only its facts are used.
    static func machine(_ line: String, isPath: Bool = false) -> RemoteEntry? {
        guard let split = line.range(of: "; ") ?? line.range(of: " ") else { return nil }
        let name = String(line[split.upperBound...])
        guard !name.isEmpty else { return nil }
        var facts: [String: String] = [:]
        for fact in line[..<split.lowerBound].split(separator: ";") {
            let kv = fact.split(separator: "=", maxSplits: 1)
            if kv.count == 2 { facts[kv[0].lowercased()] = String(kv[1]) }
        }
        let type = facts["type"]?.lowercased() ?? "file"
        if type == "pdir" || (!isPath && (type == "cdir" || !RemoteName.isSafe(name))) { return nil }
        let isDir = type == "dir"
        let isLink = type.hasPrefix("os.unix=slink") || type.hasPrefix("os.unix=symlink")
        var mode: UInt32 = isDir ? 0o040000 : (isLink ? 0o120000 : 0o100000)
        // "0644", or "0o644" from Python's pyftpdlib.
        if let m = facts["unix.mode"], let bits = UInt32(m.hasPrefix("0o") ? String(m.dropFirst(2)) : m, radix: 8) {
            mode |= bits & 0o7777
        }
        var attrs = RemoteAttributes(permissions: mode)
        if let s = facts["size"], let size = UInt64(s) { attrs.size = size }
        if let m = facts["modify"], let date = time(m) { attrs.modifyTime = RemoteAttributes.time(date) }
        let owner = facts["unix.ownername"] ?? facts["unix.owner"] ?? facts["unix.uid"] ?? ""
        let group = facts["unix.groupname"] ?? facts["unix.group"] ?? facts["unix.gid"] ?? ""
        let long = owner.isEmpty ? "" : "x 1 \(owner) \(group.isEmpty ? "-" : group)"
        return RemoteEntry(name: name, longName: long, attributes: attrs)
    }

    /// Made once: a listing of 10,000 entries used to build 10,000 formatters. DateFormatter's
    /// parsing is thread-safe, so the shared ones serve every connection.
    private static func posix(_ format: String, utc: Bool) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        if utc { f.timeZone = TimeZone(identifier: "UTC") }
        f.dateFormat = format
        return f
    }
    private static let mlsdFormat = posix("yyyyMMddHHmmss", utc: true)
    private static let lsTimeFormat = posix("MMM d HH:mm yyyy", utc: true)
    private static let lsYearFormat = posix("MMM d yyyy", utc: true)
    private static let dosShortFormat = posix("MM-dd-yy hh:mma", utc: false)
    private static let dosLongFormat = posix("MM-dd-yyyy hh:mma", utc: false)

    /// "20261205101500" or "20261205101500.123", always UTC.
    static func time(_ text: String) -> Date? {
        let digits = text.prefix(14)
        guard digits.count == 14 else { return nil }
        return mlsdFormat.date(from: String(digits))
    }

    /// One line of `ls -l` style LIST output (Unix servers), or the DOS style IIS sends.
    static func unix(_ line: String) -> RemoteEntry? {
        let fields = line.split(separator: " ", omittingEmptySubsequences: true)
        if let dos = dos(line, fields) { return dos }
        guard fields.count >= 9, let kind = fields[0].first, "-dlbcps".contains(kind) else { return nil }
        // The name is everything after the 8th field, spaces included.
        var rest = Substring(line)
        for _ in 0..<8 {
            rest = rest.drop(while: { $0 == " " })
            rest = rest.drop(while: { $0 != " " })
        }
        var name = String(rest.dropFirst())
        if kind == "l", let arrow = name.range(of: " -> ") { name = String(name[..<arrow.lowerBound]) }
        guard RemoteName.isSafe(name) else { return nil }
        var mode: UInt32 = kind == "d" ? 0o040000 : (kind == "l" ? 0o120000 : 0o100000)
        let symbolic = Array(fields[0].dropFirst())
        for (i, c) in symbolic.prefix(9).enumerated() where c != "-" && c != "S" && c != "T" {
            mode |= UInt32(1) << UInt32(8 - i)
        }
        var attrs = RemoteAttributes(permissions: mode)
        attrs.size = UInt64(fields[4])
        if let date = lsDate(String(fields[5]), String(fields[6]), String(fields[7])) {
            attrs.modifyTime = RemoteAttributes.time(date)
        }
        return RemoteEntry(name: name, longName: "\(fields[0]) \(fields[1]) \(fields[2]) \(fields[3])", attributes: attrs)
    }

    /// "Dec 5 13:12" (this year, or last year if that would be in the future) or "Dec 5 2025".
    /// The time is taken as UTC, which vsftpd and most servers send by default.
    static func lsDate(_ month: String, _ day: String, _ yearOrTime: String) -> Date? {
        if yearOrTime.contains(":") {
            let f = lsTimeFormat
            let year = Calendar.current.component(.year, from: Date())
            guard let date = f.date(from: "\(month) \(day) \(yearOrTime) \(year)") else { return nil }
            return date > Date().addingTimeInterval(86400) ? f.date(from: "\(month) \(day) \(yearOrTime) \(year - 1)") : date
        }
        return lsYearFormat.date(from: "\(month) \(day) \(yearOrTime)")
    }

    /// "12-05-26  01:12PM       <DIR>          folder" / "12-05-26  01:12PM   1234 file.txt".
    private static func dos(_ line: String, _ fields: [Substring]) -> RemoteEntry? {
        guard fields.count >= 4, fields[0].count == 8 || fields[0].count == 10, fields[0].contains("-"),
              fields[1].hasSuffix("AM") || fields[1].hasSuffix("PM") else { return nil }
        var rest = Substring(line)
        for _ in 0..<3 {
            rest = rest.drop(while: { $0 == " " })
            rest = rest.drop(while: { $0 != " " })
        }
        let name = String(rest.drop(while: { $0 == " " }))
        guard RemoteName.isSafe(name) else { return nil }
        let isDir = fields[2] == "<DIR>"
        var attrs = RemoteAttributes(permissions: isDir ? 0o040000 : 0o100000)
        if !isDir { attrs.size = UInt64(fields[2]) }
        let f = fields[0].count == 8 ? dosShortFormat : dosLongFormat
        if let date = f.date(from: "\(fields[0]) \(fields[1])") { attrs.modifyTime = RemoteAttributes.time(date) }
        return RemoteEntry(name: name, longName: "", attributes: attrs)
    }
}
