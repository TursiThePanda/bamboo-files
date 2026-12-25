import Foundation

/// The line in front of each volume that is not the start-up disk.
///
/// A share that has stopped answering holds every thread that asks it something, for as long as it stays
/// silent, and cancelling the caller does not bring the thread back. The folder list, the inspector, the
/// preview pane and the status line each ask again at every click, so a few minutes in a window with such a
/// share used up the threads Dispatch gives an app: folders on healthy disks no longer loaded and the app
/// could not quit (#101).
///
/// So at most `slots` questions are out on one volume at a time. The rest wait here without a thread, leave
/// the line at once when their caller is cancelled, and go on when the volume answers. A healthy volume
/// never notices: eight questions at once is more than a disk or a share answers faster than in turn.
/// Listing a folder may take any free place; the smaller questions (flags, sizes, previews) leave
/// `slots - detailSlots` places to it, so a folder still opens while they are busy.
///
/// Long work that is the point of a job (copying, packing) does not go through here.
final class VolumeGate: @unchecked Sendable {
    static let shared = VolumeGate(volumeOf: VolumeGate.mountPoint)

    enum Kind: Sendable { case listing, detail }
    static let slots = 8
    static let detailSlots = 5

    private struct Line {
        var running = 0
        var details = 0
        var waiters: [(id: UInt64, kind: Kind, continuation: CheckedContinuation<Void, Error>)] = []
    }
    private let lock = NSLock()
    private var lines: [String: Line] = [:]
    private var next: UInt64 = 0
    private let volumeOf: @Sendable (String) -> String?

    /// `volumeOf`: the volume a path is on, nil for the start-up disk (which has no line).
    init(volumeOf: @escaping @Sendable (String) -> String?) { self.volumeOf = volumeOf }

    /// Runs `work` on a Dispatch thread once its volume has a free place. Throws CancellationError, without
    /// running it, when the caller is cancelled while it waits. Once started it runs to the end, and its
    /// place is held until then.
    func run<T: Sendable>(on url: URL, _ kind: Kind = .detail, qos: DispatchQoS.QoSClass = .userInitiated,
                          _ work: @escaping @Sendable () throws -> T) async throws -> T {
        guard let volume = volume(of: url) else { return try await offMainBlocking(qos: qos, work) }
        try await enter(volume, kind)
        defer { leave(volume, kind) }
        return try await offMainBlocking(qos: qos, work)
    }

    /// The same for work that can stop early (see `offMainBlocking(stoppable:)`).
    func run<T: Sendable>(on url: URL, _ kind: Kind = .detail, qos: DispatchQoS.QoSClass = .userInitiated,
                          stoppable work: @escaping @Sendable (_ cancelled: @escaping @Sendable () -> Bool) throws -> T) async throws -> T {
        guard let volume = volume(of: url) else { return try await offMainBlocking(qos: qos, stoppable: work) }
        try await enter(volume, kind)
        defer { leave(volume, kind) }
        return try await offMainBlocking(qos: qos, stoppable: work)
    }

    /// A place taken only if one is free right now, for a caller that would rather go without the answer
    /// than wait. Returns what gives the place back (call it once), or nil when the volume is busy.
    func placeNow(on url: URL, _ kind: Kind = .detail) -> (@Sendable () -> Void)? {
        guard let volume = volume(of: url) else { return {} }
        lock.lock()
        defer { lock.unlock() }
        var line = lines[volume] ?? Line()
        guard Self.admits(line, kind) else { return nil }
        line.running += 1
        if kind == .detail { line.details += 1 }
        lines[volume] = line
        return { [self] in leave(volume, kind) }
    }

    /// Questions that are out on the volume of `url` right now, and those waiting for a place.
    func state(of url: URL) -> (running: Int, waiting: Int) {
        guard let volume = volume(of: url) else { return (0, 0) }
        return lock.withLock { (lines[volume]?.running ?? 0, lines[volume]?.waiters.count ?? 0) }
    }

    private func volume(of url: URL) -> String? { url.isFileURL ? volumeOf(url.plainPath) : nil }

    private static func admits(_ line: Line, _ kind: Kind) -> Bool {
        line.running < slots && (kind == .listing || line.details < detailSlots)
    }

    private func enter(_ volume: String, _ kind: Kind) async throws {
        let id = lock.withLock { () -> UInt64 in next += 1; return next }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                lock.lock()
                var line = lines[volume] ?? Line()
                if Task.isCancelled {
                    lock.unlock()
                    c.resume(throwing: CancellationError())
                } else if Self.admits(line, kind) {
                    line.running += 1
                    if kind == .detail { line.details += 1 }
                    lines[volume] = line
                    lock.unlock()
                    c.resume()
                } else {
                    line.waiters.append((id, kind, c))
                    lines[volume] = line
                    lock.unlock()
                }
            }
        } onCancel: {
            lock.lock()
            let at = lines[volume]?.waiters.firstIndex { $0.id == id }
            let gone = at.flatMap { lines[volume]?.waiters.remove(at: $0) }
            lock.unlock()
            gone?.continuation.resume(throwing: CancellationError())
        }
    }

    private func leave(_ volume: String, _ kind: Kind) {
        lock.lock()
        guard var line = lines[volume] else { lock.unlock(); return }
        line.running -= 1
        if kind == .detail { line.details -= 1 }
        // The places go to the first in line that may take them: a listing, or a detail while details have room.
        var go: [CheckedContinuation<Void, Error>] = []
        var i = 0
        while i < line.waiters.count, line.running < Self.slots {
            if Self.admits(line, line.waiters[i].kind) {
                let w = line.waiters.remove(at: i)
                line.running += 1
                if w.kind == .detail { line.details += 1 }
                go.append(w.continuation)
            } else {
                i += 1
            }
        }
        lines[volume] = line.running == 0 && line.waiters.isEmpty ? nil : line
        lock.unlock()
        for c in go { c.resume() }
    }

    // MARK: Which volume

    nonisolated(unsafe) private static var mounts: [String] = []
    nonisolated(unsafe) private static var mountsRead = Date.distantPast
    private static let mountLock = NSLock()

    /// The mount point of the volume `path` is on, from the mount table (which answers without asking any
    /// volume); nil for the start-up disk and what belongs to the system.
    static func mountPoint(of path: String) -> String? {
        mountLock.lock()
        defer { mountLock.unlock() }
        if -mountsRead.timeIntervalSinceNow > 1 {
            mountsRead = Date()
            mounts = []
            let n = Int(getfsstat(nil, 0, MNT_NOWAIT))
            if n > 0 {
                let list = UnsafeMutablePointer<statfs>.allocate(capacity: n)
                defer { list.deallocate() }
                let got = Int(getfsstat(list, Int32(n * MemoryLayout<statfs>.stride), MNT_NOWAIT))
                for i in 0..<max(0, min(got, n)) {
                    let point = withUnsafePointer(to: &list[i].f_mntonname) {
                        $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
                    }
                    if point == "/" || ["/System/", "/private/", "/Library/", "/dev"].contains(where: point.hasPrefix) { continue }
                    mounts.append(point)
                }
            }
        }
        return mounts.filter { path == $0 || path.hasPrefix($0 + "/") }.max { $0.count < $1.count }
    }
}

/// A question that may never be answered, asked from a background thread that will not wait for ever.
///
/// One question per `key` is out at a time. While it is out (its volume does not answer), asking again gives
/// nil at once, so a volume that stays silent holds one thread per kind of question and nobody waits for it
/// twice. Its late answer is thrown away.
enum Patience {
    nonisolated(unsafe) private static var out: Set<String> = []
    private static let lock = NSLock()

    private final class Box<T>: @unchecked Sendable { var value: T? }

    /// The answer, or nil when it did not come within `seconds` or the last question with this key is still out.
    /// Blocks the calling thread for up to `seconds`: never call it on the main thread.
    static func ask<T: Sendable>(_ key: String, wait seconds: TimeInterval, _ work: @escaping @Sendable () -> T) -> T? {
        guard lock.withLock({ out.insert(key).inserted }) else { return nil }
        let box = Box<T>(), done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            let value = work()
            lock.withLock { box.value = value; _ = out.remove(key) }
            done.signal()
        }
        guard done.wait(timeout: .now() + seconds) == .success else { return nil }
        return lock.withLock { box.value }
    }

    /// Whether the last question with this key is still waiting for its answer.
    static func isOut(_ key: String) -> Bool { lock.withLock { out.contains(key) } }
}
