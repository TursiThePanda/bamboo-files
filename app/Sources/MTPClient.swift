import Foundation
import os

/// Who may use the phone's one channel next. Everything the user asked for (listing, copying,
/// deleting) is foreground and goes before background work, in no promised order among
/// themselves; background work (thumbnails) starts only when nothing is running and no
/// foreground request waits. A caller that cancels gives up its place in the line. A background
/// request that is already running is not interrupted: it is short.
final class MTPGate: @unchecked Sendable {
    private let cond = NSCondition()
    private var busy = false
    private var foregroundWaiting = 0
    private var backgroundWaiting = 0

    /// For tests: how many foreground and background callers are waiting for the channel.
    var waiting: (foreground: Int, background: Int) {
        cond.lock(); defer { cond.unlock() }
        return (foregroundWaiting, backgroundWaiting)
    }

    /// Waits for the channel and takes it. Returns false, without the channel, as soon as
    /// `cancelled` says so; `holdWhile` keeps a background caller waiting for other reasons
    /// (a copy for this phone is queued). Both closures are called without the gate's lock,
    /// polled every 50 ms (500 ms while `holdWhile` holds) and checked again once the channel is taken, so they may take any
    /// lock of the caller's; they must not call into the client.
    func enter(background: Bool, cancelled: () -> Bool = { false }, holdWhile: () -> Bool = { false }) -> Bool {
        if !background {
            cond.lock()
            defer { cond.unlock() }
            foregroundWaiting += 1
            defer { foregroundWaiting -= 1 }
            while true {
                cond.unlock()
                let gone = cancelled()
                cond.lock()
                if gone {
                    // Background work may have waited for this caller only.
                    cond.broadcast()
                    return false
                }
                if !busy { break }
                cond.wait(until: Date().addingTimeInterval(0.1))
            }
            busy = true
            return true
        }
        cond.lock(); backgroundWaiting += 1; cond.unlock()
        defer { cond.lock(); backgroundWaiting -= 1; cond.unlock() }
        while true {
            if cancelled() { return false }
            let held = holdWhile()
            if !held {
                cond.lock()
                if !busy && foregroundWaiting == 0 {
                    busy = true
                    cond.unlock()
                    // The answers may have changed while the channel was being taken.
                    if cancelled() { leave(); return false }
                    if !holdWhile() { return true }
                    leave()
                    continue
                }
                cond.unlock()
            }
            cond.lock()
            // A copy can hold the thumbnails for an hour: ask rarely then. leave() wakes it anyway.
            cond.wait(until: Date().addingTimeInterval(held ? 0.5 : 0.05))
            cond.unlock()
        }
    }

    func leave() {
        cond.lock()
        busy = false
        cond.broadcast()
        cond.unlock()
    }
}


/// How urgent a request to the phone is.
enum MTPPriority: Sendable {
    /// What the user waits for: listings, copies, deletes.
    case foreground
    /// What can wait: thumbnails now, parts of videos later.
    case background
}

/// A thumbnail the phone sent, written to the file the caller named.
struct MTPThumbnail: Sendable, Equatable {
    let bytes: Int
    /// How long the phone took to answer, as the helper measured it.
    let milliseconds: Int
    /// The most a thumbnail may be (a real one is a few KB); the helper stops at the same limit.
    static let maxBytes = 4 * 1024 * 1024
}

/// The phone has no thumbnail for this file. The connection is fine.
struct MTPNoThumbnail: Error {}

/// The phone cannot send this part of a file: it has no partial read, or only a 32 bit one and
/// the part starts at 4 GiB or later. The connection is fine; the file keeps its icon.
struct MTPNoPartial: Error {}

/// The phone does not move this item to another folder; it is where it was. Copying it works.
struct MTPCannotMove: LocalizedError {
    var errorDescription: String? { String(localized: "The phone refused the request.") }
}

/// One phone through mtp-session. Requests are sent one at a time, foreground ones first.
final class MTPClient: @unchecked Sendable, RemoteClient {
    let key: String
    /// Tells this session from an earlier one of the same phone (an object address can be reused).
    let sessionID = UUID()
    var sizesAreExact: Bool { false }
    private let process = Process()
    private let input: FileHandle
    private let output: FileHandle
    private let gate = MTPGate()
    private var buffer = Data()
    private let state = OSAllocatedUnfairLock(initialState: (alive: true, lastUse: Date(), foreground: 0, holding: false))

    var isAlive: Bool { state.withLock { $0.alive } && process.isRunning }
    var lastUse: Date { state.withLock { $0.lastUse } }
    /// Whether a request the user asked for is running or waiting for the channel (a listing, a
    /// stat, a copy); thumbnails do not count, or they would hold the phone against Droidmount.
    /// The idle close must not end the session under such a request.
    /// A running request that changes something (rm, mv, mkdir, touch, put, get, and any kind
    /// not known here) keeps the session busy until it ends or the phone goes, however long it
    /// is silent: cutting it off would leave a half-deleted folder or a half-written file.
    /// A request that only reads (list, stat, storages) and shows no sign of life (no start, no
    /// progress line) for `stuckAfter` does not count: a phone that hangs there must not keep the
    /// session from Droidmount for ever. So a hung listing with a delete behind it that has not
    /// started lets the session close; a running delete with a listing behind it does not.
    var isBusy: Bool {
        state.withLock { $0.holding || ($0.foreground > 0 && Date().timeIntervalSince($0.lastUse) < Self.stuckAfter) }
    }
    nonisolated(unsafe) static var stuckAfter: TimeInterval = 300

    /// Whether a request of this kind may be cut off when it shows no sign of life. Only reads
    /// without consequences; a kind not listed holds the session.
    static func isReadOnly(_ op: String) -> Bool { ["list", "stat", "storages"].contains(op) }

    /// What the housekeeping tick does with an open session: close it when the phone is gone, or
    /// when it is not busy and a mounter wants it (`yield`) or it is idle and no tab shows it.
    static func closesSession(plugged: Bool, busy: Bool, yield: Bool, idle: Bool, shown: Bool) -> Bool {
        !plugged || (!busy && (yield || (idle && !shown)))
    }
    /// For tests: callers waiting for the channel.
    var waitingRequests: (foreground: Int, background: Int) { gate.waiting }
    var hasPermissions: Bool { false }

    /// Starts `helper` with `arguments` and waits for its "ready" line.
    init(key: String, helper: URL, arguments: [String]) throws {
        self.key = key
        guard FileManager.default.isExecutableFile(atPath: helper.path) else {
            throw RemoteError.connection(String(localized: "This copy of Bamboo Files was built without Android phone support."))
        }
        let toHelper = Pipe(), fromHelper = Pipe()
        process.executableURL = helper
        process.arguments = arguments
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

    /// Ends the session and returns at once (callers run on the main thread: eject, the idle
    /// check, quitting). The session counts as closed from here on; the helper is asked to quit
    /// when the running request is done, and is terminated after `closeGrace` seconds whatever
    /// the phone does, so a phone that stopped answering cannot keep the session open.
    func close() {
        state.withLock { $0.alive = false }
        let p = process
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.closeGrace) { if p.isRunning { p.terminate() } }
        DispatchQueue.global().async { [self] in
            _ = gate.enter(background: false)
            try? input.write(contentsOf: Data("quit\n".utf8))
            try? input.close()
            gate.leave()
        }
    }

    /// How long a closed session's helper may take to let go of the phone before it is killed.
    static let closeGrace: TimeInterval = 3

    /// The thumbnail the phone keeps for a picture, as the phone's own bytes in `local` (a
    /// JPEG on Android; Bamboo never reads it itself, the decoder service does). Foreground
    /// requests always go first. Returns nil when the phone answered that it has no thumbnail
    /// for the file (nothing is left in `local`). That nil holds for this connection only: the
    /// phone sends the same answer in rare cases for a temporary problem, so never store it on
    /// disk; remember it in memory at most. Any other failure (busy, timeout, USB) throws, and
    /// the caller may retry later. Throws CancellationError when
    /// `cancelled` turned true before the request went out; `holdWhile` keeps it waiting.
    func thumbnail(_ path: String, to local: URL, cancelled: () -> Bool = { false },
                   holdWhile: () -> Bool = { false }) throws -> MTPThumbnail? {
        do {
            let lines = try request(["thumb", path, local.path], priority: .background,
                                    cancelled: cancelled, holdWhile: holdWhile)
            guard let t = lines.first(where: { $0.first == "t" }), t.count >= 3, let n = Int(t[1]) else {
                throw RemoteError.unexpected("thumb")
            }
            // The helper stops at the same limit; this is the second wall, if it is an older helper.
            if n > MTPThumbnail.maxBytes {
                try? FileManager.default.removeItem(at: local)
                return nil
            }
            return MTPThumbnail(bytes: n, milliseconds: Int(t[2]) ?? 0)
        } catch is MTPNoThumbnail {
            try? FileManager.default.removeItem(at: local)
            return nil
        }
    }

    /// BAM-101: up to `length` bytes of a file from `offset`, written to `local` (a part of a
    /// video for the decoder). The helper keeps inside the file and cuts `length` to its own
    /// limit, and the phone may send less than asked: go by `bytes` of the result (0 at or after
    /// the end). Background, like thumbnails: it waits for the channel behind everything the
    /// user asked for, and each part is a request of its own, so listings and copies go between
    /// the parts. Throws MTPNoPartial when the phone cannot read parts (or past 4 GiB),
    /// CancellationError when `cancelled` turned true before the request went out.
    func range(_ path: String, offset: Int64, length: Int, to local: URL, cancelled: () -> Bool = { false },
               holdWhile: () -> Bool = { false }) throws -> MTPThumbnail {
        guard offset >= 0, length > 0 else { throw RemoteError.unexpected("range") }
        let lines = try request(["range", path, String(offset), String(length), local.path], priority: .background,
                                cancelled: cancelled, holdWhile: holdWhile)
        guard let t = lines.first(where: { $0.first == "t" }), t.count >= 3, let n = Int(t[1]), n >= 0, n <= length else {
            throw RemoteError.unexpected("range")
        }
        return MTPThumbnail(bytes: n, milliseconds: Int(t[2]) ?? 0)
    }

    // MARK: RemoteClient

    func list(_ path: String) throws -> [RemoteEntry] { try list(path, cancelled: { false }) }

    /// `cancelled`: the folder is not wanted any more. A listing that still waits for the channel (a
    /// copy is running) then throws CancellationError instead of holding its thread until the end of
    /// the copy (#8); one that has started runs to its end.
    func list(_ path: String, cancelled: () -> Bool) throws -> [RemoteEntry] {
        let lines = try request(["list", path], cancelled: cancelled)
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

    func makeDirectory(_ path: String) throws { _ = try request(["mkdir", path]) }
    func createEmptyFile(_ path: String) throws { _ = try request(["touch", path]) }
    func removeRecursively(_ path: String) throws { _ = try request(["rm", path]) }
    func removeEmptyDirectory(_ path: String) throws {
        // The raw listing: list() leaves out names it does not trust, and those count too.
        guard try request(["list", path]).isEmpty else { throw RemoteError.connection(String(localized: "The folder is not empty.")) }
        _ = try request(["rm", path])
    }
    func rename(_ from: String, to: String) throws { _ = try request(["mv", from, to]) }
    /// MTP keeps no Unix permissions.
    func setPermissions(_ path: String, _ mode: UInt32) throws {}

    func download(_ remote: String, to local: URL, progress: (Int64) -> Bool) throws {
        _ = try withoutActuallyEscaping(progress) { try request(["get", remote, local.path], progress: $0) }
        // libmtp makes it 0740: a program for the owner, as far as Finder can tell (#12).
        chmod(local.path, 0o644)
    }

    func upload(_ local: URL, to remote: String, mode: UInt32, progress: (Int64) -> Bool) throws {
        _ = try withoutActuallyEscaping(progress) { try request(["put", local.path, remote], progress: $0) }
    }

    // MARK: Protocol

    /// Sends one request and returns its "e", "s" and "t" lines ("t" with its tag). A cancelled
    /// transfer returns normally: the job sees its own cancel flag, as with the other protocols.
    /// A background request waits behind foreground ones. Any request throws CancellationError if
    /// `cancelled` turns true while it waits.
    private func request(_ fields: [String], progress: ((Int64) -> Bool)? = nil,
                         priority: MTPPriority = .foreground, cancelled: () -> Bool = { false },
                         holdWhile: () -> Bool = { false }) throws -> [[String]] {
        if priority == .foreground { state.withLock { $0.foreground += 1 } }
        defer { if priority == .foreground { state.withLock { $0.foreground -= 1 } } }
        guard gate.enter(background: priority == .background, cancelled: cancelled, holdWhile: holdWhile) else {
            throw CancellationError()
        }
        defer { gate.leave() }
        let holds = priority == .foreground && !Self.isReadOnly(fields.first ?? "")
        if holds { state.withLock { $0.holding = true } }
        defer { if holds { state.withLock { $0.holding = false } } }
        return try { () throws -> [[String]] in
            guard state.withLock({ $0.alive }) else {
                throw RemoteError.connection(String(localized: "The connection to the phone was closed."))
            }
            // Only what the user asked for counts as use: thumbnails must not keep the session
            // open past the idle close (MTPHousekeeping) or hold the phone against Droidmount.
            let counts = priority == .foreground
            if counts { state.withLock { $0.lastUse = Date() } }
            defer { if counts { state.withLock { $0.lastUse = Date() } } }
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
                case "t": result.append(reply)
                case "p":
                    if priority == .foreground { state.withLock { $0.lastUse = Date() } }
                    if let progress, !stopped, let n = Int64(reply.count > 1 ? reply[1] : ""), !progress(n) {
                        stopped = true
                        kill(process.processIdentifier, SIGUSR1)
                    }
                case "err":
                    if reply.count > 1, reply[1] == "cancel" { return [] }
                    if reply.count > 1, reply[1] == "nothumb" { throw MTPNoThumbnail() }
                    if reply.count > 1, reply[1] == "nopartial" || reply[1] == "nooffset64" { throw MTPNoPartial() }
                    if reply.count > 1, reply[1] == "gone" { state.withLock { $0.alive = false } }
                    throw Self.error(reply, opening: false)
                default: continue
                }
            }
        }()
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
        // A phone's names are not trusted either: "../x" or "a/b" would leave the folder on download.
        guard f.count >= 4, RemoteName.isSafe(f[0]) else { return nil }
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
        case "gone":
            let lost = String(localized: "The phone is no longer connected.")
            guard reply.count > 3 else { return RemoteError.connection(lost) }
            return RemoteError.connection(lost + " " + leftAs(reply[3]))
        case "nomove": return MTPCannotMove()
        case "left": return RemoteError.status(4, leftAs(message))
        case "changed": return RemoteError.status(4, String(localized: "The file was changed on the phone in the meantime, so it was not replaced."))
        case "exist": return RemoteError.status(4, String(localized: "An item with this name already exists on the phone."))
        case "case": return RemoteError.status(4, String(localized: "“\(message)” is already there. A phone does not tell upper and lower case apart, so it would be replaced.", comment: "%@ is the name of a file on the phone"))
        case "isdir": return RemoteError.status(4, String(localized: "A folder with this name already exists on the phone."))
        case "inval" where message.contains("storage"):
            return RemoteError.status(8, "")
        default:
            return RemoteError.status(4, message.isEmpty ? String(localized: "The phone refused the request.") : message)
        }
    }

    private static func leftAs(_ name: String) -> String {
        String(localized: "The change stopped halfway: the item may now be called “\(name)”, in its old folder or in the new one.", comment: "Phone; %@ is a file or folder name")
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
