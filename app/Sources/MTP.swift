import AppKit
import os

// Android phones browsed by Bamboo itself over MTP, without macFUSE. A phone is one more
// server address, mtp://<phone key>/<storage>/<path>, served by the helper Contents/Helpers/
// mtp-session (one process per phone, see app/MTPHelper/mtp-session.c for the protocol).
//
// A disk always wins: when Droidmount or Bamboo Phones can mount the phone (macFUSE ready),
// Bamboo uses that volume and opens no session of its own. Only one program can hold a
// phone's MTP session, so Bamboo's session is closed as soon as a mounter is ready and no
// copy needs it, and when nothing uses it for a while. See DESIGN.md "Phones without macFUSE".

/// One plugged-in phone, as IOKit sees it.
struct PluggedPhone: Hashable, Sendable {
    /// Product name ("Pixel 9 Pro").
    let name: String
    /// The host part of the phone's addresses: its USB serial number, or its USB port.
    let key: String
    /// libusb's bus number and device address, which mtp-session opens.
    let bus: Int
    let address: Int

    var rootURL: URL { URL(string: "mtp://\(key)/")! }
}

/// The phones known to the helper side, kept current by PhoneDetector. Read from any thread.
enum MTPPhones {
    private static let phones = OSAllocatedUnfairLock(initialState: [String: PluggedPhone]())

    static func set(_ list: [PluggedPhone]) {
        phones.withLock { $0 = Dictionary(list.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a }) }
    }

    static func phone(_ key: String) -> PluggedPhone? { phones.withLock { $0[key] } }

    /// The phone's name for a mtp:// address, for tabs and the path bar.
    static func name(_ key: String) -> String {
        phone(key)?.name ?? String(localized: "Android phone", comment: "Name shown for a plugged-in phone that does not report its own name.")
    }
}

/// Bamboo's MTP sessions, one per phone.
final class MTPSessions: @unchecked Sendable {
    static let shared = MTPSessions()
    private let lock = NSLock()
    private var clients: [String: MTPClient] = [:]
    private var opening: [String: NSLock] = [:]

    func client(for url: URL) throws -> MTPClient {
        guard let target = RemoteTarget(url), target.scheme == "mtp" else {
            throw RemoteError.connection(String(localized: "Not a phone address"))
        }
        let key = target.host
        let gate = lock.withLock { () -> NSLock in
            if let g = opening[key] { return g }
            let g = NSLock()
            opening[key] = g
            return g
        }
        gate.lock()
        defer { gate.unlock() }
        if let c = lock.withLock({ clients[key] }), c.isAlive { return c }
        guard let phone = MTPPhones.phone(key) else {
            throw RemoteError.connection(String(localized: "The phone is not plugged in."))
        }
        let c = try MTPClient(phone: phone)
        lock.withLock { clients[key] = c }
        return c
    }

    /// Keys of the phones with an open session.
    var openKeys: [String] { lock.withLock { clients.filter { $0.value.isAlive }.map(\.key) } }

    func lastUse(_ key: String) -> Date? { lock.withLock { clients[key]?.lastUse } }

    /// Ends the session, so another app (Droidmount, Bamboo Phones) can open the phone.
    func close(_ key: String) {
        let c = lock.withLock { clients.removeValue(forKey: key) }
        c?.close()
    }
}

/// One phone through mtp-session. Requests are sent one at a time.
final class MTPClient: @unchecked Sendable, RemoteClient {
    let key: String
    private let process = Process()
    private let input: FileHandle
    private let output: FileHandle
    private let lock = NSLock()
    private var buffer = Data()
    private let state = OSAllocatedUnfairLock(initialState: (alive: true, lastUse: Date()))

    var isAlive: Bool { state.withLock { $0.alive } && process.isRunning }
    var lastUse: Date { state.withLock { $0.lastUse } }
    var hasPermissions: Bool { false }

    static var helper: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/mtp-session") }

    init(phone: PluggedPhone) throws {
        key = phone.key
        guard FileManager.default.isExecutableFile(atPath: Self.helper.path) else {
            throw RemoteError.connection(String(localized: "This copy of Bamboo Files was built without Android phone support."))
        }
        let toHelper = Pipe(), fromHelper = Pipe()
        process.executableURL = Self.helper
        process.arguments = ["--bus", String(phone.bus), "--address", String(phone.address)]
        process.standardInput = toHelper
        process.standardOutput = fromHelper
        process.standardError = FileHandle.nullDevice
        input = toHelper.fileHandleForWriting
        output = fromHelper.fileHandleForReading
        try process.run()
        let first = try readLine()
        guard first.first == "ready" else {
            process.terminate()
            throw Self.error(first, opening: true)
        }
    }

    func close() {
        state.withLock { $0.alive = false }
        lock.withLock {
            try? input.write(contentsOf: Data("quit\n".utf8))
            try? input.close()
        }
        // The helper releases the phone and ends; make sure it does.
        let p = process
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { if p.isRunning { p.terminate() } }
    }

    // MARK: RemoteClient

    func list(_ path: String) throws -> [RemoteEntry] {
        let lines = try request(["list", path])
        let entries = lines.compactMap(Self.entry)
        if path == "/" && entries.isEmpty {
            throw RemoteError.connection(String(localized: """
                The phone shares no storage. Unlock it, choose File transfer in its USB notification, \
                then reload (⌘R).
                """))
        }
        return entries
    }

    func stat(_ path: String) throws -> RemoteAttributes {
        if path == "/" || path.isEmpty { return RemoteAttributes(permissions: 0o040755) }
        guard let e = try request(["stat", path]).compactMap(Self.entry).first else {
            throw RemoteError.status(2, "")
        }
        return e.attributes
    }

    func exists(_ path: String) -> Bool { (try? stat(path)) != nil }
    func makeDirectory(_ path: String) throws { _ = try request(["mkdir", path]) }
    func createEmptyFile(_ path: String) throws { _ = try request(["touch", path]) }
    func removeRecursively(_ path: String) throws { _ = try request(["rm", path]) }
    func removeEmptyDirectory(_ path: String) throws {
        guard try list(path).isEmpty else { throw RemoteError.connection(String(localized: "The folder is not empty.")) }
        _ = try request(["rm", path])
    }
    func rename(_ from: String, to: String) throws { _ = try request(["mv", from, to]) }
    /// MTP keeps no Unix permissions.
    func setPermissions(_ path: String, _ mode: UInt32) throws {}

    func download(_ remote: String, to local: URL, progress: (Int64) -> Bool) throws {
        _ = try withoutActuallyEscaping(progress) { try request(["get", remote, local.path], progress: $0) }
    }

    func upload(_ local: URL, to remote: String, mode: UInt32, progress: (Int64) -> Bool) throws {
        _ = try withoutActuallyEscaping(progress) { try request(["put", local.path, remote], progress: $0) }
    }

    // MARK: Protocol

    /// Sends one request and returns its "e" and "s" lines. A cancelled transfer returns
    /// normally: the job sees its own cancel flag, as with the other protocols.
    private func request(_ fields: [String], progress: ((Int64) -> Bool)? = nil) throws -> [[String]] {
        try lock.withLock {
            guard state.withLock({ $0.alive }) else {
                throw RemoteError.connection(String(localized: "The connection to the phone was closed."))
            }
            state.withLock { $0.lastUse = Date() }
            defer { state.withLock { $0.lastUse = Date() } }
            let line = fields.map(Self.escape).joined(separator: "\t") + "\n"
            do { try input.write(contentsOf: Data(line.utf8)) } catch {
                state.withLock { $0.alive = false }
                throw RemoteError.connection(String(localized: "The phone is no longer connected."))
            }
            var result: [[String]] = []
            var stopped = false
            while true {
                let reply = try readLine()
                switch reply.first {
                case "ok": return result
                case "e", "s": result.append(Array(reply.dropFirst()))
                case "p":
                    if let progress, !stopped, let n = Int64(reply.count > 1 ? reply[1] : ""), !progress(n) {
                        stopped = true
                        kill(process.processIdentifier, SIGUSR1)
                    }
                case "err":
                    if reply.count > 1, reply[1] == "cancel" { return [] }
                    if reply.count > 1, reply[1] == "gone" { state.withLock { $0.alive = false } }
                    throw Self.error(reply, opening: false)
                default: continue
                }
            }
        }
    }

    /// One line from the helper, split and unescaped. Throws when the helper has ended.
    private func readLine() throws -> [String] {
        while true {
            if let nl = buffer.firstIndex(of: 0x0A) {
                let line = String(decoding: buffer[buffer.startIndex..<nl], as: UTF8.self)
                buffer.removeSubrange(buffer.startIndex...nl)
                return line.components(separatedBy: "\t").map(Self.unescape)
            }
            let chunk = output.availableData
            if chunk.isEmpty {
                state.withLock { $0.alive = false }
                throw RemoteError.connection(String(localized: "The phone is no longer connected."))
            }
            buffer.append(chunk)
        }
    }

    private static func entry(_ f: [String]) -> RemoteEntry? {
        guard f.count >= 4 else { return nil }
        var a = RemoteAttributes()
        a.permissions = f[1] == "d" ? 0o040755 : 0o100644
        a.size = UInt64(f[2])
        // A storage has no date (0): show none rather than 1 January 1970.
        if let t = Int64(f[3]), t > 0 { a.modifyTime = UInt32(clamping: t) }
        return RemoteEntry(name: f[0], longName: "", attributes: a)
    }

    private static func error(_ reply: [String], opening: Bool) -> Error {
        let code = reply.count > 1 ? reply[1] : ""
        let message = reply.count > 2 ? reply[2] : ""
        switch code {
        case "noent": return RemoteError.status(2, "")
        case "busy":
            return RemoteError.connection(String(localized: """
                The phone is in use by another app (Droidmount, Android File Transfer or OpenMTP). \
                Quit it, or open the phone's disk if it shows one.
                """))
        case "nodevice":
            return RemoteError.connection(String(localized: """
                No phone in File transfer mode was found. Unlock the phone and choose File transfer \
                in its USB notification.
                """))
        case "gone": return RemoteError.connection(String(localized: "The phone is no longer connected."))
        case "exist": return RemoteError.status(4, String(localized: "An item with this name already exists on the phone."))
        case "isdir": return RemoteError.status(4, String(localized: "A folder with this name already exists on the phone."))
        case "inval" where message.contains("storage"):
            return RemoteError.status(8, "")
        default:
            return RemoteError.status(4, message.isEmpty ? String(localized: "The phone refused the request.") : message)
        }
    }

    private static func escape(_ s: String) -> String {
        var out = ""
        for c in s.unicodeScalars {
            switch c {
            case "%": out += "%25"
            case "\t": out += "%09"
            case "\n": out += "%0A"
            case "\r": out += "%0D"
            default: out.unicodeScalars.append(c)
            }
        }
        return out
    }

    private static func unescape(_ s: String) -> String {
        guard s.contains("%") else { return s }
        var bytes: [UInt8] = []
        let u = Array(s.utf8)
        var i = 0
        while i < u.count {
            if u[i] == 0x25, i + 2 < u.count, let h = UInt8(String(decoding: u[i + 1...i + 2], as: UTF8.self), radix: 16) {
                bytes.append(h)
                i += 3
            } else {
                bytes.append(u[i])
                i += 1
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}

/// Keeps Bamboo's MTP sessions out of the way of the disk mount, every few seconds:
/// - a phone that is unplugged takes its tabs home;
/// - a session ends when a mounter (Droidmount, Bamboo Phones) is ready and no copy needs it,
///   or when no tab shows the phone and nothing was asked of it for 30 s;
/// - a tab on a phone that now has a volume moves to the same folder on the volume.
@MainActor
enum MTPHousekeeping {
    private static var timer: Timer?
    static let idleClose: TimeInterval = 30
    /// Phones the user chose to browse in Bamboo although a mounter is ready: their session is
    /// not ended for the mounter's sake. Forgotten when the phone is unplugged.
    static var browsedByChoice: Set<String> = []

    static func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            MainActor.assumeIsolated { tick() }
        }
    }

    /// Whether Droidmount or Bamboo Phones would mount a plugged-in phone.
    static var mounterReady: Bool {
        let service = PhoneService.shared
        return Phones.droidmountIsRunning || (service.isAvailable && service.enabled && service.isReady && service.agentIsRunning)
    }

    /// The phone row's eject: end the session and send the phone's tabs home.
    static func eject(_ key: String) {
        if busyKeys.contains(key) {
            let name = MTPPhones.name(key)
            Alerts.error(String(localized: "“\(name)” is in use", comment: "The placeholder is a phone's name."),
                         detail: String(localized: "Bamboo Files is still copying to or from the phone. Eject it when the copy has finished."))
            return
        }
        MTPSessions.shared.close(key)
        browsedByChoice.remove(key)
        for tab in WindowRestore.openWindows.flatMap({ $0.panes.flatMap(\.tabs) }) where tab.url.isMTP && tab.url.host == key {
            tab.go(to: FileManager.default.homeDirectoryForCurrentUser, recordHistory: false)
        }
        PhoneDetector.shared.sessions.remove(key)
    }

    /// The same folder on the phone's disk. Droidmount's file system shows the storages as top
    /// folders, except a phone with one storage, whose contents are the top level; whichever
    /// of the two exists is the one.
    private static func onVolume(_ path: String, _ volume: URL) -> URL {
        let parts = path.split(separator: "/").map(String.init)
        let withStorage = parts.reduce(volume) { $0.appendingPathComponent($1) }
        let withoutStorage = parts.dropFirst().reduce(volume) { $0.appendingPathComponent($1) }
        if FileManager.default.fileExists(atPath: withStorage.path) { return withStorage }
        if FileManager.default.fileExists(atPath: withoutStorage.path) { return withoutStorage }
        return volume
    }

    /// Phones a copy in the queue still needs.
    private static var busyKeys: Set<String> {
        Set(FileQueue.shared.jobs.compactMap { job -> [String]? in
            switch job.state {
            case .waiting, .running, .paused: return ([job.destination] + job.sources).filter(\.isMTP).compactMap(\.host)
            default: return nil
            }
        }.flatMap { $0 })
    }

    static func tick() {
        let plugged = Set(PhoneDetector.shared.phones.map(\.key))
        browsedByChoice.formIntersection(plugged)
        let tabs = WindowRestore.openWindows.flatMap { $0.panes.flatMap(\.tabs) }
        let volumes = VolumesStore.shared.local.filter(\.isPhone)

        for tab in tabs where tab.url.isMTP {
            let key = tab.url.host ?? ""
            if !plugged.contains(key) {
                tab.go(to: FileManager.default.homeDirectoryForCurrentUser, recordHistory: false)
            } else if let volume = volumes.first(where: { $0.name == MTPPhones.name(key) }) {
                tab.go(to: onVolume(tab.url.path, volume.url), recordHistory: false)
            }
        }

        let busy = busyKeys
        let shown = Set(tabs.filter { $0.url.isMTP }.compactMap { $0.url.host })
        let sessions = MTPSessions.shared
        for key in sessions.openKeys where !busy.contains(key) {
            let idle = Date().timeIntervalSince(sessions.lastUse(key) ?? .distantPast) > idleClose
            let yield = mounterReady && !browsedByChoice.contains(key)
            if !plugged.contains(key) || yield || (idle && !shown.contains(key)) {
                sessions.close(key)
            }
        }
        let open = Set(sessions.openKeys)
        if PhoneDetector.shared.sessions != open { PhoneDetector.shared.sessions = open }
    }
}
