import Foundation
import CryptoKit

// Thumbnails of the files on a phone Bamboo browses over MTP (DESIGN.md "Phones without
// macFUSE"). The phone's own bytes are kept in a cache folder on disk, one file per picture, and
// the decoder service turns them into an image (Thumbnails.image); this file never reads them.
// Videos (BAM-101) use the same queue and cache: the phone makes no thumbnail for them, so the
// decoder service takes a frame from the video, reading only the parts it needs (MTPVideoReader);
// what goes into the cache is that one small picture, never a part of the video.

/// What a phone is asked for a picture of.
enum MTPThumbKind: Sendable {
    /// A picture: the thumbnail the phone keeps for it.
    case photo
    /// A video: one frame, taken by the decoder service from parts of the file read over MTP.
    case video

    static let photoExtensions: Set<String> = ["jpg", "jpeg", "png", "gif", "bmp", "webp", "heic", "heif", "dng"]
    /// What AVFoundation opens; others (mkv, webm, avi) keep their icon.
    static let videoExtensions: Set<String> = ["mp4", "m4v", "mov", "3gp", "3g2"]

    static func of(_ path: String) -> MTPThumbKind? {
        let ext = (path as NSString).pathExtension.lowercased()
        if photoExtensions.contains(ext) { return .photo }
        return videoExtensions.contains(ext) ? .video : nil
    }

    /// Part of the cache key: changes when what is stored for the kind changes.
    var tag: String {
        switch self { case .photo: return "p1"; case .video: return "v1" }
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
        for e in entries() {
            // A fetch in progress keeps its file (it would fail on the missing temp file and count
            // against the phone); a stale one is trim's.
            if e.url.lastPathComponent.hasPrefix("tmp-"), Date().timeIntervalSince(e.date) <= 3600 { continue }
            try? FileManager.default.removeItem(at: e.url)
        }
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

    /// A small picture (JPEG) of a frame of the video the reader gives access to, or nil; set by the
    /// app, which has the decoder service (BAM-101). The second argument is the file name, for its type.
    nonisolated(unsafe) static var videoFrame: @Sendable (MTPVideoReader, String) -> Data? = { _, _ in nil }
    /// A file the measurement of BAM-101 appends one line per video to (path, size, outcome, reads,
    /// bytes, phone ms, seconds, tail read); the environment variable BAMBOO_MTP_VIDEO_STATS names it.
    nonisolated(unsafe) static var statsFile: String? = ProcessInfo.processInfo.environment["BAMBOO_MTP_VIDEO_STATS"]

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
        let serial: String, path: String, kind: MTPThumbKind, cacheFile: URL, size: Int64
        private let lock = NSLock()
        private var cancelled = false
        private var finished = false
        private var retry: Retry = .no
        private var continuation: CheckedContinuation<URL?, Never>?
        private var early: URL??

        init(serial: String, path: String, kind: MTPThumbKind, cacheFile: URL, size: Int64 = 0) {
            self.serial = serial; self.path = path; self.kind = kind; self.cacheFile = cacheFile; self.size = size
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

        /// Whether the asker should queue again (set before `finish`).
        var wantsRetry: Retry {
            get { lock.withLock { retry } }
            set { lock.withLock { retry = newValue } }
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

    /// What a job that ended without a file says to its asker.
    enum Retry: Sendable {
        /// Nothing to wait for: no thumbnail, cancelled, or the file has failed enough.
        case no
        /// The request failed (the lane counts it, at most `triesPerFile` per file): ask again.
        case failed
        /// Not the file's fault (a copy or a listing held the phone): ask again after a while,
        /// without counting a try.
        case later
    }

    /// How long a row waits before it asks again after `.later`, and how often it may.
    nonisolated(unsafe) static var laterDelay: Duration = .seconds(5)
    static let laterTries = 3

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
        // A row that is still on screen asks again after a failure (the lane allows `triesPerFile`
        // per file) or when a copy kept the phone busy (not counted, and not in a tight loop).
        var laters = 0
        while true {
            let job = Job(serial: serial, path: path, kind: kind, cacheFile: cacheFile, size: size)
            let url: URL? = await withTaskCancellationHandler {
                await withCheckedContinuation { (c: CheckedContinuation<URL?, Never>) in
                    job.attach(c)
                    enqueue(job)
                }
            } onCancel: { job.cancel() }
            if let url { return url }
            if Task.isCancelled { return nil }
            switch job.wantsRetry {
            case .no: return nil
            case .failed:
                do { try await Task.sleep(for: laterDelay) } catch { return nil }
                continue
            case .later:
                laters += 1
                if laters > laterTries { return nil }
                do { try await Task.sleep(for: laterDelay) } catch { return nil }
                // While a copy runs the lane would hold the job anyway; wait it out here.
                while isCopying(serial) {
                    do { try await Task.sleep(for: laterDelay) } catch { return nil }
                }
            }
        }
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
            // The newest first: it is the row the user is looking at. Pictures before videos: one
            // video can hold the phone for tens of seconds.
            lane.queue.removeAll { $0.isCancelled }
            if let i = lane.queue.lastIndex(where: { $0.kind == .photo }) { return lane.queue.remove(at: i) }
            if let job = lane.queue.popLast() { return job }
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
        // Another ask for the same file (another size of icon) may have fetched it meanwhile.
        if PhoneThumbCache.hit(job.cacheFile) { job.finish(job.cacheFile); return }
        PhoneThumbCache.ensureDirectory()
        let temp = PhoneThumbCache.temporary()
        defer { try? FileManager.default.removeItem(at: temp) }
        do {
            let fetched: MTPThumbnail?
            switch job.kind {
            case .photo:
                fetched = try client.thumbnail(job.path, to: temp, cancelled: { job.isCancelled },
                                               holdWhile: { isCopying(serial) })
            case .video:
                fetched = try video(job, client, to: temp)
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
        } catch is MTPLater {
            note(serial, job.fileKey, outcome: .later)
            job.wantsRetry = .later
            job.finish(nil)
        } catch {
            note(serial, job.fileKey, outcome: .failed)
            let used = state.withLock { lanes[serial]?.failures[job.fileKey, default: 0] ?? triesPerFile }
            job.wantsRetry = used < triesPerFile ? .failed : .no
            job.finish(nil)
        }
    }

    /// The frame of a video as a small picture in `temp`; nil: the video keeps its icon (a limit,
    /// no partial reads on this phone, or a file the decoder cannot take a frame from). Throws
    /// what the lane counts as a failure (the phone did not answer), CancellationError when the
    /// asker went away, and MTPLater when the video is not at fault.
    private static func video(_ job: Job, _ client: MTPClient, to temp: URL) throws -> MTPThumbnail? {
        let serial = job.serial
        let reader = MTPVideoReader(client: client, path: job.path, size: job.size,
                                    cancelled: { job.isCancelled }, holdWhile: { isCopying(serial) })
        let jpeg = videoFrame(reader, (job.path as NSString).lastPathComponent)
        reader.end()
        var outcome = "error"
        defer { recordStats(job, reader, outcome) }
        if job.isCancelled || reader.stop == .dropped { outcome = "dropped"; throw CancellationError() }
        if let jpeg, !jpeg.isEmpty, jpeg.count <= 4 << 20 {
            try jpeg.write(to: temp)
            outcome = "frame"
            return MTPThumbnail(bytes: jpeg.count, milliseconds: Int(reader.seconds * 1000))
        }
        switch reader.stop {
        case .overBudget: outcome = "over-budget"; return nil
        case .noPartial: outcome = "no-partial"; return nil
        case .phone: outcome = "phone"; throw RemoteError.connection("The phone did not send the parts of the video.")
        default: break
        }
        if reader.wasWaiting { outcome = "later"; throw MTPLater() }
        outcome = "no-frame"
        return nil
    }

    private static func recordStats(_ job: Job, _ reader: MTPVideoReader, _ outcome: String) {
        guard let statsFile else { return }
        let r = reader.summary
        let line = [job.path, String(job.size), outcome, String(r.reads), String(r.bytes), String(r.phoneMilliseconds),
                    String(format: "%.1f", reader.seconds), r.touchedTail ? "tail" : "head"].joined(separator: "\t") + "\n"
        if let h = FileHandle(forWritingAtPath: statsFile) ?? (FileManager.default.createFile(atPath: statsFile, contents: nil) ? FileHandle(forWritingAtPath: statsFile) : nil) {
            h.seekToEndOfFile()
            h.write(Data(line.utf8))
            try? h.close()
        }
    }

    /// The video was not at fault (the phone's channel was kept by a copy or a listing): not
    /// remembered as "none", not counted against the phone; the next ask tries again.
    struct MTPLater: Error {}

    private enum Outcome { case none, stored(Int64), failed, later }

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
            case .later:
                break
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
