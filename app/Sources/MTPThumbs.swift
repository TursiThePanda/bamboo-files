import Foundation
import CryptoKit

// Thumbnails of the files on a phone Bamboo browses over MTP (DESIGN.md "Phones without
// macFUSE"). The phone's own bytes are kept in a cache folder on disk, one file per picture, and
// the decoder service turns them into an image (Thumbnails.image); this file never reads them.
// Written for pictures first; videos (BAM-101) add a kind and the way their file is made, and
// use the same queue and cache.

/// What a phone is asked for a picture of.
enum MTPThumbKind: Sendable {
    /// A picture: the thumbnail the phone keeps for it.
    case photo

    static let photoExtensions: Set<String> = ["jpg", "jpeg", "png", "gif", "bmp", "webp", "heic", "heif", "dng"]

    static func of(_ path: String) -> MTPThumbKind? {
        let ext = (path as NSString).pathExtension.lowercased()
        return photoExtensions.contains(ext) ? .photo : nil
    }

    /// Part of the cache key: changes when what is stored for the kind changes.
    var tag: String {
        switch self { case .photo: return "p1" }
    }
}

/// The thumbnails kept on disk: the phone's bytes, named by a hash of serial + path + size + date,
/// so a changed file gets a new one (an MTP handle is not the same from one session to the next).
/// Only pictures the phone sent are kept: "the phone has no thumbnail" is never written here,
/// because Android answers some temporary problems the same way.
enum PhoneThumbCache {
    static let limit: Int64 = 200 << 20

    nonisolated(unsafe) private static var customDirectory: URL?
    private static let lock = NSLock()

    /// A folder of its own for tests.
    static func use(directory: URL?) { lock.withLock { customDirectory = directory } }

    static var directory: URL {
        if let d = lock.withLock({ customDirectory }) { return d }
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent(Bundle.main.bundleIdentifier ?? "Bamboo Files", isDirectory: true)
            .appendingPathComponent("phone-thumbs", isDirectory: true)
    }

    static func file(serial: String, path: String, size: Int64, modified: Date?, kind: MTPThumbKind) -> URL {
        let text = [kind.tag, serial, path, String(size), String(Int64(modified?.timeIntervalSince1970 ?? 0))].joined(separator: "\n")
        let name = SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(name + ".thumb")
    }

    static func ensureDirectory() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// A new file's name inside the folder, so it can be renamed into place.
    static func temporary() -> URL {
        directory.appendingPathComponent("tmp-\(UUID().uuidString)")
    }

    /// Whether the cache has this file; a hit counts as use (the oldest unused go first).
    static func hit(_ file: URL) -> Bool {
        guard let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > 0 else { return false }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        return true
    }

    private static func entries() -> [(url: URL, size: Int64, date: Date)] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
        return urls.compactMap { url in
            guard let v = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            return (url, Int64(v.fileSize ?? 0), v.contentModificationDate ?? .distantPast)
        }
    }

    static func totalBytes() -> Int64 { entries().reduce(0) { $0 + $1.size } }

    /// Deletes the oldest files until the folder holds at most `limit` bytes, and files a
    /// crashed copy left half written.
    static func trim(to limit: Int64 = PhoneThumbCache.limit) {
        var all = entries()
        for e in all where e.url.lastPathComponent.hasPrefix("tmp-") && Date().timeIntervalSince(e.date) > 3600 {
            try? FileManager.default.removeItem(at: e.url)
        }
        all.removeAll { $0.url.lastPathComponent.hasPrefix("tmp-") }
        var total = all.reduce(0) { $0 + $1.size }
        guard total > limit else { return }
        for e in all.sorted(by: { $0.date < $1.date }) where total > limit {
            if (try? FileManager.default.removeItem(at: e.url)) != nil { total -= e.size }
        }
    }

    /// Settings: forget every thumbnail.
    static func removeAll() {
        for e in entries() { try? FileManager.default.removeItem(at: e.url) }
    }
}

/// The queue of thumbnails to fetch, one lane per phone. A row that scrolls into view asks; the
/// ask waits ~150 ms (fast scrolling asks for nothing), then queues behind the others of its
/// phone, newest first; a row that scrolled away (the asker is cancelled) leaves the queue, and
/// that is the only way out: the queue has no cap, so a big window of small icons gets them all. One
/// request at a time goes to the phone, behind everything the user asked for (MTPClient's
/// gate), and none while a copy to or from the phone is queued or running. Three failures in a
/// row (a locked phone, a cable pulled) stop the lane for 30 s; what is queued waits and goes on
/// after the pause, unless the phone is gone, which empties the queue at once.
enum MTPThumbs {
    nonisolated(unsafe) static var delay: Duration = .milliseconds(150)
    static let failuresBeforePause = 3
    nonisolated(unsafe) static var pause: TimeInterval = 30
    /// A path whose request failed this many times is not asked again while the connection lasts.
    static let triesPerFile = 2

    /// The open session of a phone, never a new one: a thumbnail must not keep the phone from
    /// Droidmount (set by the app, which looks the session up without opening one).
    nonisolated(unsafe) static var clientFor: @Sendable (String) -> MTPClient? = { _ in nil }

    private static let state = NSLock()
    nonisolated(unsafe) private static var lanes: [String: Lane] = [:]
    nonisolated(unsafe) private static var copying: Set<String> = []

    /// The phones a copy needs now; their thumbnails wait. Called from any thread.
    static func setCopying(_ keys: Set<String>) { state.withLock { copying = keys } }
    static func isCopying(_ key: String) -> Bool { state.withLock { copying.contains(key) } }

    /// Called once when the app starts.
    static func startUp() {
        PhoneThumbCache.ensureDirectory()
        DispatchQueue.global(qos: .utility).async { PhoneThumbCache.trim() }
    }

    final class Job: @unchecked Sendable {
        let serial: String, path: String, kind: MTPThumbKind, cacheFile: URL
        private let lock = NSLock()
        private var cancelled = false
        private var finished = false
        private var continuation: CheckedContinuation<URL?, Never>?
        private var early: URL??

        init(serial: String, path: String, kind: MTPThumbKind, cacheFile: URL) {
            self.serial = serial; self.path = path; self.kind = kind; self.cacheFile = cacheFile
        }

        /// What the phone's answer is remembered by: the cache's key (path, size, date), so a
        /// file replaced during the connection is tried again.
        var fileKey: String { cacheFile.lastPathComponent }

        var isCancelled: Bool { lock.withLock { cancelled } }

        /// Takes the asker's continuation; if the job ended before, answers at once.
        func attach(_ c: CheckedContinuation<URL?, Never>) {
            let ready: URL?? = lock.withLock {
                if let e = early { return e }
                continuation = c
                return nil
            }
            if let ready { c.resume(returning: ready) }
        }

        func finish(_ url: URL?) {
            let c: CheckedContinuation<URL?, Never>? = lock.withLock {
                if finished { return nil }
                finished = true
                let c = continuation
                continuation = nil
                if c == nil { early = .some(url) }
                return c
            }
            c?.resume(returning: url)
        }

        func cancel() {
            lock.withLock { cancelled = true }
            MTPThumbs.drop(self)
            finish(nil)
        }
    }

    private final class Lane {
        var queue: [Job] = []
        var running = false
        var consecutiveFailures = 0
        var pausedUntil = Date.distantPast
        var clientID: UUID?
        /// In memory only, for this connection (BAM-99: Android also says "none" for some
        /// temporary problems, so it must never reach the disk).
        var noThumbnail: Set<String> = []
        var failures: [String: Int] = [:]
        var bytesSinceTrim: Int64 = 0
    }

    /// The cache file with the phone's thumbnail of this file, or nil: no thumbnail, not now, or
    /// the asker went away. `size` is the file's size from the listing; `modified` its date.
    static func file(serial: String, path: String, size: Int64, modified: Date?) async -> URL? {
        guard size > 0, let kind = MTPThumbKind.of(path) else { return nil }
        let cacheFile = PhoneThumbCache.file(serial: serial, path: path, size: size, modified: modified, kind: kind)
        if PhoneThumbCache.hit(cacheFile) { return cacheFile }
        do { try await Task.sleep(for: delay) } catch { return nil }
        let job = Job(serial: serial, path: path, kind: kind, cacheFile: cacheFile)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<URL?, Never>) in
                job.attach(c)
                enqueue(job)
            }
        } onCancel: { job.cancel() }
    }

    private static func enqueue(_ job: Job) {
        var start = false
        var refuse = false
        state.withLock {
            let lane = lanes[job.serial] ?? Lane()
            lanes[job.serial] = lane
            if job.isCancelled {
                refuse = true
                return
            }
            lane.queue.append(job)
            if !lane.running { lane.running = true; start = true }
        }
        if refuse { job.finish(nil) }
        if start { DispatchQueue.global(qos: .utility).async { work(job.serial) } }
    }

    fileprivate static func drop(_ job: Job) {
        state.withLock { lanes[job.serial]?.queue.removeAll { $0 === job } }
    }

    private static func next(_ serial: String) -> Job? {
        state.withLock {
            guard let lane = lanes[serial] else { return nil }
            // The newest first: it is the row the user is looking at.
            while let job = lane.queue.popLast() {
                if !job.isCancelled { return job }
            }
            lane.running = false
            return nil
        }
    }

    private static func work(_ serial: String) {
        while waitOutPause(serial), let job = next(serial) {
            run(job)
        }
    }

    /// Waits while the lane is paused. False when the phone went away meanwhile: everything
    /// queued is answered nil at once and the lane stops.
    private static func waitOutPause(_ serial: String) -> Bool {
        while true {
            let (paused, id): (Bool, UUID?) = state.withLock {
                guard let lane = lanes[serial] else { return (false, nil) }
                return (Date() < lane.pausedUntil, lane.clientID)
            }
            guard paused else { return true }
            let client = clientFor(serial)
            if client == nil || !(client?.isAlive ?? false) {
                let released: [Job] = state.withLock {
                    guard let lane = lanes[serial] else { return [] }
                    let q = lane.queue
                    lane.queue = []
                    lane.running = false
                    lane.pausedUntil = .distantPast
                    return q
                }
                released.forEach { $0.finish(nil) }
                return false
            }
            if let c = client, c.sessionID != id {
                // A new connection: the pause was for the old one.
                state.withLock { lanes[serial]?.pausedUntil = .distantPast }
                return true
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    private static func run(_ job: Job) {
        let serial = job.serial
        guard let client = clientFor(serial), client.isAlive else { job.finish(nil); return }
        let id = client.sessionID
        let skip: Bool = state.withLock {
            guard let lane = lanes[serial] else { return true }
            if lane.clientID != id {
                lane.clientID = id
                lane.noThumbnail = []
                lane.failures = [:]
                lane.consecutiveFailures = 0
                lane.pausedUntil = .distantPast
            }
            return lane.noThumbnail.contains(job.fileKey) || lane.failures[job.fileKey, default: 0] >= triesPerFile
        }
        if skip { job.finish(nil); return }
        PhoneThumbCache.ensureDirectory()
        let temp = PhoneThumbCache.temporary()
        defer { try? FileManager.default.removeItem(at: temp) }
        do {
            let fetched: MTPThumbnail?
            switch job.kind {
            case .photo:
                fetched = try client.thumbnail(job.path, to: temp, cancelled: { job.isCancelled },
                                               holdWhile: { isCopying(serial) })
            }
            guard let fetched else {
                note(serial, job.fileKey, outcome: .none)
                job.finish(nil)
                return
            }
            try? FileManager.default.removeItem(at: job.cacheFile)
            try FileManager.default.moveItem(at: temp, to: job.cacheFile)
            let trim = note(serial, job.fileKey, outcome: .stored(Int64(fetched.bytes)))
            if trim { DispatchQueue.global(qos: .utility).async { PhoneThumbCache.trim() } }
            job.finish(job.cacheFile)
        } catch is CancellationError {
            job.finish(nil)
        } catch {
            note(serial, job.fileKey, outcome: .failed)
            job.finish(nil)
        }
    }

    private enum Outcome { case none, stored(Int64), failed }

    /// Updates the lane; true when the cache should be trimmed now.
    @discardableResult
    private static func note(_ serial: String, _ path: String, outcome: Outcome) -> Bool {
        let trim: Bool = state.withLock {
            guard let lane = lanes[serial] else { return false }
            switch outcome {
            case .none:
                lane.noThumbnail.insert(path)
                lane.consecutiveFailures = 0
            case .stored(let n):
                lane.consecutiveFailures = 0
                lane.failures[path] = nil
                lane.bytesSinceTrim += n
                if lane.bytesSinceTrim > 8 << 20 { lane.bytesSinceTrim = 0; return true }
            case .failed:
                lane.failures[path, default: 0] += 1
                lane.consecutiveFailures += 1
                if lane.consecutiveFailures >= failuresBeforePause {
                    lane.consecutiveFailures = 0
                    lane.pausedUntil = Date().addingTimeInterval(pause)
                }
            }
            return false
        }
        return trim
    }
}
