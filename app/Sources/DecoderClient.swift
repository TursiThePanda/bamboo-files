import Foundation
import CoreGraphics
import IOSurface
import ImageIO

/// The app's side of "Bamboo Decoder.xpc" (DESIGN.md "Sandboxed decoder service"). Untrusted
/// pictures are parsed there, in a sandbox that has no path to open, only the descriptor passed
/// here. A crash or a hang of the service gives nil, never takes the app with it.
/// The calls block their thread: call them from `offMainBlocking` (a Dispatch thread), never from
/// the main thread or the cooperative pool of Swift concurrency (BAM-31).
enum DecoderClient {
    private static let state = NSLock()
    nonisolated(unsafe) private static var shared: NSXPCConnection?

    private final class Box<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: T?
        var value: T? { lock.lock(); defer { lock.unlock() }; return stored }
        func set(_ v: T) { lock.lock(); stored = v; lock.unlock() }
    }

    private static func connection() -> NSXPCConnection {
        state.lock()
        defer { state.unlock() }
        if let shared { return shared }
        let c = NSXPCConnection(serviceName: AppIdentity.sub("decoder"))
        c.remoteObjectInterface = .decoder()
        c.invalidationHandler = { [weak c] in
            state.lock(); if shared === c { shared = nil }; state.unlock()
        }
        c.resume()
        shared = c
        return c
    }

    /// Ends `c` and forgets it, so the next call gets a new connection and launchd starts the
    /// service again; the stuck process goes with the old connection.
    private static func drop(_ c: NSXPCConnection) {
        state.lock(); if shared === c { shared = nil }; state.unlock()
        warmState.lock(); warmUps[ObjectIdentifier(c)] = nil; warmState.unlock()   // an address may be reused by a new connection
        c.invalidate()
    }

    /// `unavailable`: the service did not come up (see `warm`); not retried.
    private enum Outcome { case done, failed, timedOut, unavailable }

    // BAM-134: after a failed warm-up the calls of the next few seconds fail at once instead of
    // each waiting for the same dead service (up to 60 s each, twice).
    private static let backoff = NSLock()
    nonisolated(unsafe) private static var unavailableUntil = Date.distantPast

    // BAM-31: a cold service (first start after an install or an update, signature checks) can take
    // longer than a call's timeout to answer its first request. The calls then timed out together,
    // each timeout ended the connection (and with it the service), and the next round started cold
    // again: no picture ever came. So the first call on a connection waits for the service to
    // answer a trivial request, with its own long timeout; the others wait for that call, and their
    // timeouts count only from the moment the service is up.
    // These waits block their thread, so the calls must come from Dispatch threads, never from the
    // cooperative pool of Swift concurrency (see `offMainBlocking`). No lock is held while waiting.
    private final class WarmUp: @unchecked Sendable {
        enum State { case idle, running, ready, failed, dead }   // failed: the connection broke at once; dead: the 60 s fuse ran out
        let cond = NSCondition()
        var state = State.idle
        func finish(_ s: State) { cond.lock(); if state == .running { state = s }; cond.broadcast(); cond.unlock() }
    }
    private static let warmState = NSLock()
    nonisolated(unsafe) private static var warmUps: [ObjectIdentifier: WarmUp] = [:]

    private static func warm(_ c: NSXPCConnection) -> WarmUp.State {
        warmState.lock()
        let w: WarmUp
        if let known = warmUps[ObjectIdentifier(c)] { w = known } else {
            w = WarmUp()
            warmUps[ObjectIdentifier(c)] = w
        }
        warmState.unlock()

        w.cond.lock()
        if w.state == .idle {
            w.state = .running
            w.cond.unlock()
            if let proxy = c.remoteObjectProxyWithErrorHandler({ _ in w.finish(.failed) }) as? DecoderProtocol {
                proxy.hello(probePath: "/") { _, _ in w.finish(.ready) }
                // NSXPCConnection is not Sendable; it is only handed to drop(), which takes `state` itself.
                nonisolated(unsafe) weak let weakConnection = c
                DispatchQueue.global().asyncAfter(deadline: .now() + 60) {
                    w.cond.lock(); let stuck = w.state == .running; w.cond.unlock()
                    if stuck { w.finish(.dead); if let c = weakConnection { drop(c) } }
                }
            } else {
                w.finish(.failed)
            }
            w.cond.lock()
        }
        while w.state == .running { w.cond.wait() }
        let result = w.state
        w.cond.unlock()
        if result != .ready {   // the next call tries again (the connection may still be good after an interruption)
            warmState.lock(); if warmUps[ObjectIdentifier(c)] === w { warmUps[ObjectIdentifier(c)] = nil }; warmState.unlock()
        }
        return result
    }

    /// Thumbnails come dozens at a time; only a few of them may be in the service at once, so a
    /// slow batch cannot starve the picture the user opened (which does not wait here). The line
    /// is async (BAM-134): a waiting row holds no thread, and a cancelled row leaves the line.
    ///
    /// One line per volume (#101): opening the file happens in this process, and on a share that has
    /// stopped answering it never returns. With one line for everything, three pictures on such a share
    /// took all three places for good and no thumbnail was made anywhere else.
    private static func thumbnailSlots(for url: URL) -> AsyncGate {
        let parts = url.path.split(separator: "/", maxSplits: 2, omittingEmptySubsequences: true)
        let place = parts.count >= 2 && parts[0] == "Volumes" ? String(parts[1]) : "/"
        return thumbnailLock.withLock {
            if let line = thumbnailLines[place] { return line }
            let line = AsyncGate(slots: 3)
            thumbnailLines[place] = line
            return line
        }
    }
    nonisolated(unsafe) private static var thumbnailLines: [String: AsyncGate] = [:]
    private static let thumbnailLock = NSLock()

    /// One try: the value (nil when the service answered nil or failed) and how it ended.
    private static func attempt<T: Sendable>(timeout: Double, _ body: (DecoderProtocol, @escaping @Sendable (T?) -> Void) -> Void) -> (T?, Outcome) {
        let sem = DispatchSemaphore(value: 0)
        let box = Box<T>()
        let failed = Box<Bool>()
        backoff.lock(); let held = unavailableUntil > Date(); backoff.unlock()
        if held { return (nil, .unavailable) }
        let c = connection()
        switch warm(c) {
        case .ready: break
        case .dead:   // the fuse ran out: the service does not come up; the next calls need not wait for it
            backoff.lock(); unavailableUntil = Date().addingTimeInterval(5); backoff.unlock()
            return (nil, .unavailable)
        default:      // the connection just broke (another call dropped it, the service crashed): one retry on a new one
            return (nil, .failed)
        }
        let proxy = c.remoteObjectProxyWithErrorHandler { _ in failed.set(true); sem.signal() } as? DecoderProtocol
        guard let proxy else { return (nil, .failed) }
        body(proxy) { value in
            if let value { box.set(value) }
            sem.signal()
        }
        if sem.wait(timeout: .now() + timeout) == .timedOut {
            // The request keeps a thread of the service busy. A few stuck files would take all its
            // threads and every later picture would wait for its own timeout, so end the connection.
            drop(c)
            return (box.value, box.value == nil ? .timedOut : .done)
        }
        return (box.value, failed.value == true ? .failed : .done)
    }

    /// One call; nil when the service fails, is killed or does not answer within `timeout` seconds.
    /// A timeout ends the connection to the service (see `attempt`). Calls running on that
    /// connection then fail through no fault of their own, so a failure (not a timeout) is
    /// tried once more on a fresh connection.
    private static func call<T: Sendable>(timeout: Double, _ body: (DecoderProtocol, @escaping @Sendable (T?) -> Void) -> Void) -> T? {
        callOutcome(timeout: timeout, body).0
    }

    /// `call` with how it ended, for the caller that must tell "the service said no" from "the
    /// service did not answer".
    private static func callOutcome<T: Sendable>(timeout: Double, _ body: (DecoderProtocol, @escaping @Sendable (T?) -> Void) -> Void) -> (T?, Outcome) {
        let first = attempt(timeout: timeout, body)
        if first.1 != .failed { return first }
        return attempt(timeout: timeout, body)
    }

#if DECODER_TESTING
    /// Test hook (scripts/decoder-images.sh): the service blocks for `seconds`; true if it answered.
    nonisolated static func stall(seconds: Int, timeout: Double) -> Bool {
        let ok: Bool? = call(timeout: timeout) { p, done in p.stall(seconds: seconds) { done(true) } }
        return ok == true
    }
#endif

    /// A read-only handle on a regular file: never a pipe or a device (opening those could block
    /// or have effects), and the size is capped as the service caps it.
    /// `largest`: 2 GB for pictures, which are mapped whole. Films are read in pieces (#14).
    private static func open(_ url: URL, largest: Int64 = 2 << 30) -> FileHandle? {
        let fd = Darwin.open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size > 0, st.st_size <= largest else {
            Darwin.close(fd)
            return nil
        }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    // MARK: Pictures

    /// ImageIO's properties of the first picture (keys as ImageIO's constants), plus `typeKey`
    /// and `countKey`. nil: not a picture, or the service could not read it.
    nonisolated(unsafe) static let typeKey = "bamboo.type" as CFString
    nonisolated(unsafe) static let countKey = "bamboo.count" as CFString

    nonisolated static func imageInfo(_ url: URL) -> [CFString: Any]? {
        guard let file = open(url) else { return nil }
        let data: Data? = call(timeout: 10) { p, done in p.imageInfo(of: file) { done($0) } }
        withExtendedLifetime(file) {}
        guard let data, data.count < 1 << 20,
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        else { return nil }
        return keyed(plist)
    }

    private nonisolated static func keyed(_ d: [String: Any]) -> [CFString: Any] {
        var out: [CFString: Any] = [:]
        for (k, v) in d { out[k as CFString] = convert(v) }
        return out
    }

    private nonisolated static func convert(_ v: Any) -> Any {
        if let d = v as? [String: Any] { return keyed(d) }
        if let a = v as? [Any] { return a.map(convert) }
        return v
    }

    /// The picture upright at most `maxPixels` on its long side, and its stored size.
    nonisolated static func decodeImage(_ url: URL, maxPixels: Int, fromImageAlways: Bool = true) -> (image: CGImage, width: Int, height: Int)? {
        if case .image(let image, let w, let h) = decodeImageChecked(url, maxPixels: maxPixels, fromImageAlways: fromImageAlways) { return (image, w, h) }
        return nil
    }

    enum Decoded: @unchecked Sendable {
        case image(CGImage, width: Int, height: Int)
        /// The service looked at the file and gave nothing: not a picture it takes.
        case notAPicture
        /// No verdict: the service did not answer (timeout, crash), or the file could not be opened.
        case noAnswer
        /// The service is not up (the warm-up fuse ran out; calls are held back for a few seconds):
        /// says nothing about the file and must not be counted against it.
        case unavailable
    }

    /// `decodeImage` that says why it gave nothing: only `notAPicture` is the file's fault.
    nonisolated static func decodeImageChecked(_ url: URL, maxPixels: Int, fromImageAlways: Bool = true) -> Decoded {
        guard let file = open(url) else { return .noAnswer }
        struct Result: @unchecked Sendable { let surface: IOSurface; let w: Int; let h: Int }
        let (r, outcome): (Result?, Outcome) = callOutcome(timeout: 10) { p, done in
            p.decodeImage(of: file, maxPixels: maxPixels, fromImageAlways: fromImageAlways) { s, w, h in
                done(s.map { Result(surface: $0, w: w, h: h) })
            }
        }
        withExtendedLifetime(file) {}
        guard let r else {
            switch outcome {
            case .done: return .notAPicture
            case .unavailable: return .unavailable
            case .failed, .timedOut: return .noAnswer
            }
        }
        guard SafeNumber.isPictureSize(r.w, r.h), let image = cgImage(r.surface) else { return .notAPicture }
        return .image(image, width: r.w, height: r.h)
    }

    /// BAM-134: a thumbnail for a row. At most three are in the service at once; the rest wait
    /// without a thread (the wait is async), and the blocking part runs on a Dispatch thread,
    /// never on the cooperative pool. Throws CancellationError when the row went away.
    static func thumbnail(_ url: URL, maxPixels: Int, fromImageAlways: Bool = false) async throws -> Decoded {
        try await thumbnailSlots(for: url).run {
            try await offMainBlocking(qos: .utility) { decodeImageChecked(url, maxPixels: maxPixels, fromImageAlways: fromImageAlways) }
        }
    }

    /// The pictures of an animated file with their delays, or nil (not animated, over the limits,
    /// or the service failed): then the viewer keeps the first picture. Frames are wrapped without
    /// a copy, as in `decodeImage`.
    nonisolated static func decodeAnimation(_ url: URL, maxPixels: Int) -> (frames: [CGImage], delays: [Double], width: Int, height: Int)? {
        guard let file = open(url) else { return nil }
        struct Result: @unchecked Sendable { let surfaces: [IOSurface]; let delays: [Double]; let w: Int; let h: Int }
        let r: Result? = call(timeout: 30) { p, done in
            p.decodeAnimation(of: file, maxPixels: maxPixels) { s, d, w, h in
                // Element by element: an array that holds something else must not end the app (#141).
                let surfaces = (s as [Any]?)?.compactMap { $0 as? IOSurface }
                let delays = (d as [Any]).compactMap { ($0 as? NSNumber)?.doubleValue }
                done(surfaces.map { Result(surfaces: $0, delays: delays, w: w, h: h) })
            }
        }
        withExtendedLifetime(file) {}
        guard let r, r.surfaces.count > 1, r.surfaces.count <= maxFrames, r.delays.count == r.surfaces.count,
              SafeNumber.isPictureSize(r.w, r.h) else { return nil }
        var frames: [CGImage] = []
        for s in r.surfaces {
            guard let image = cgImage(s) else { return nil }
            frames.append(image)
        }
        return (frames, r.delays.map(SafeNumber.delay), r.w, r.h)
    }

    /// The most pictures the app takes from one animation (the service caps them too).
    static let maxFrames = 1000

    /// A file for one try of a call that writes. It has no name from the start, so nothing is left of it
    /// whatever happens, and only this try's request can reach it.
    private final class Scratch: @unchecked Sendable {
        let forService: FileHandle
        private let fd: Int32

        init?() {
            let path = NSTemporaryDirectory() + "bamboo-decoder-" + UUID().uuidString
            fd = Darwin.open(path, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { return nil }
            let other = Darwin.open(path, O_WRONLY | O_CLOEXEC | O_NOFOLLOW)
            unlink(path)
            guard other >= 0 else { Darwin.close(fd); return nil }
            forService = FileHandle(fileDescriptor: other, closeOnDealloc: true)
        }

        deinit { if fd >= 0 { Darwin.close(fd) } }

        /// false: nothing is in it, or the disk did not take it.
        func copy(to output: FileHandle) -> Bool {
            var buffer = [UInt8](repeating: 0, count: 1 << 20), at: off_t = 0
            do {
                while true {
                    let n = pread(fd, &buffer, buffer.count, at)
                    guard n >= 0 else { return false }
                    if n == 0 { break }
                    try output.write(contentsOf: buffer[0..<n])
                    at += off_t(n)
                }
                guard at > 0 else { return false }
                try output.synchronize()
                return true
            } catch { return false }
        }
    }

    /// A call that writes a file. Every try writes into one of its own: when another call's timeout
    /// drops the connection, the first request may still run in the service after the second one has
    /// answered, and it wrote into the file that had become the user's picture by then (#129).
    /// `output` gets a copy, a file the service never had a handle on (#124).
    private static func write<T: Sendable>(to output: FileHandle, timeout: Double, isWritten: (T) -> Bool,
                                           _ body: (DecoderProtocol, FileHandle, @escaping @Sendable (T?) -> Void) -> Void) -> T? {
        for _ in 0..<2 {
            guard let scratch = Scratch() else { return nil }
            let (value, outcome) = attempt(timeout: timeout) { p, done in body(p, scratch.forService, done) }
            if let value { return !isWritten(value) || scratch.copy(to: output) ? value : nil }
            if outcome != .failed { return nil }
        }
        return nil
    }

    /// Has the service write `url`'s picture with `orientation`, and puts it into `output` (a file the
    /// app made); true when all of it is there. What is in it is the service's word alone.
    nonisolated static func rotateImage(_ url: URL, to output: URL, orientation: Int) -> Bool {
        guard let file = open(url) else { return false }
        let fd = Darwin.open(output.path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return false }
        let out = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let ok: Bool? = write(to: out, timeout: 60, isWritten: { $0 }) { p, scratch, done in
            p.rotateImage(of: file, to: scratch, orientation: orientation) { done($0) }
        }
        withExtendedLifetime(file) {}
        withExtendedLifetime(out) {}
        return ok == true
    }

    /// BAM-42: has the service write `url`'s picture as `format` into `output` (a file the app
    /// made). 0 written, 1 failed, 2 skipped by the service (animated, several pages, RAW).
    nonisolated static func convertImage(_ url: URL, to output: URL, format: String, quality: Double,
                                         maxPixels: Int, stripMetadata: Bool) -> Int {
        guard let file = open(url) else { return 1 }
        // A new file, never a name that exists; it gets the original's permissions, not 0600.
        let fd = Darwin.open(output.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return 1 }
        var original = stat()
        if stat(url.path, &original) == 0 { _ = fchmod(fd, original.st_mode & 0o777) }
        let out = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let r: Int? = write(to: out, timeout: 120, isWritten: { $0 == 0 }) { p, scratch, done in
            p.convertImage(of: file, to: scratch, format: format, quality: quality, maxPixels: maxPixels, stripMetadata: stripMetadata) { done($0) }
        }
        withExtendedLifetime(file) {}
        withExtendedLifetime(out) {}
        return r ?? 1
    }

    // MARK: PDF and media

    private nonisolated static func plist(_ data: Data?) -> [String: Any]? {
        guard let data, data.count < 1 << 20,
              let p = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else { return nil }
        return p
    }

    /// PDF facts (keys as in `DecoderProtocol.pdfInfo`); nil: not a PDF, or the service failed.
    nonisolated static func pdfInfo(_ url: URL) -> [String: Any]? {
        guard let file = open(url) else { return nil }
        let data: Data? = call(timeout: 15) { p, done in p.pdfInfo(of: file) { done($0) } }
        withExtendedLifetime(file) {}
        return plist(data)
    }

    /// The first page of a PDF on white, at most `maxPixels` on the long side.
    nonisolated static func pdfPage(_ url: URL, maxPixels: Int) -> CGImage? {
        guard let file = open(url) else { return nil }
        struct Result: @unchecked Sendable { let surface: IOSurface }
        let r: Result? = call(timeout: 15) { p, done in
            p.pdfPage(of: file, maxPixels: maxPixels) { s, _, _ in done(s.map { Result(surface: $0) }) }
        }
        withExtendedLifetime(file) {}
        return r.flatMap { cgImage($0.surface) }
    }

    /// Duration, tracks and tags of audio or video (keys as in `DecoderProtocol.mediaInfo`).
    /// `typeHint` is the file's UTI identifier.
    nonisolated static func mediaInfo(_ url: URL, typeHint: String) -> [String: Any]? {
        guard let file = open(url, largest: 64 << 30) else { return nil }
        let data: Data? = call(timeout: 15) { p, done in p.mediaInfo(of: file, typeHint: typeHint) { done($0) } }
        withExtendedLifetime(file) {}
        return plist(data)
    }

    /// A frame of a video, upright, at most `maxPixels` on the long side.
    nonisolated static func mediaPoster(_ url: URL, typeHint: String, maxPixels: Int) -> CGImage? {
        guard let file = open(url, largest: 64 << 30) else { return nil }
        struct Result: @unchecked Sendable { let surface: IOSurface }
        let r: Result? = call(timeout: 15) { p, done in
            p.mediaPoster(of: file, typeHint: typeHint, maxPixels: maxPixels) { s, _, _ in done(s.map { Result(surface: $0) }) }
        }
        withExtendedLifetime(file) {}
        return r.flatMap { cgImage($0.surface) }
    }

    /// Answers the service's asks for the parts of a video (BAM-101) with `read`, on a thread of
    /// its own so the connection keeps delivering. `read` blocks until it has the bytes or gives up.
    private final class RangeServer: NSObject, RangeSource, @unchecked Sendable {
        private let source: @Sendable (Int64, Int) -> Data?
        init(_ source: @escaping @Sendable (Int64, Int) -> Data?) { self.source = source }
        func read(offset: Int64, length: Int, reply: @escaping (Data?) -> Void) {
            struct Reply: @unchecked Sendable { let send: (Data?) -> Void }
            let r = Reply(send: reply)
            DispatchQueue.global(qos: .utility).async { [source] in r.send(source(offset, length)) }
        }
    }

    /// A frame of a video that is not on this Mac, as a JPEG at most `maxPixels` on the long
    /// side: the service asks `read` for the parts it needs (offset, length; see RangedMedia
    /// for its limits) of the `size` bytes. nil: no frame, a limit reached, or the service failed.
    nonisolated static func rangedPosterJPEG(size: Int64, typeHint: String, maxPixels: Int,
                                             read: @escaping @Sendable (Int64, Int) -> Data?) -> Data? {
        guard size > 0 else { return nil }
        let server = RangeServer(read)
        struct Result: @unchecked Sendable { let surface: IOSurface }
        let r: Result? = call(timeout: RangedMedia.seconds + 15) { p, done in
            p.mediaPoster(ranged: server, size: size, typeHint: typeHint, maxPixels: maxPixels) { s, _, _ in done(s.map { Result(surface: $0) }) }
        }
        withExtendedLifetime(server) {}
        guard let image = r.flatMap({ cgImage($0.surface) }) else { return nil }
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }

    /// Wraps the service's surface without a copy; the surface stays locked for reading until
    /// the image is gone. Refuses anything but the fixed format (BGRA, 8 bit) and sane sizes.
    private nonisolated static func cgImage(_ s: IOSurface) -> CGImage? {
        let w = s.width, h = s.height
        guard w > 0, h > 0, w <= 16384, h <= 16384, s.pixelFormat == 0x42475241, s.bytesPerElement == 4,
              s.bytesPerRow >= w * 4, s.allocationSize >= s.bytesPerRow * h,
              s.lock(options: .readOnly, seed: nil) == 0 else { return nil }
        let held = Unmanaged.passRetained(s)
        guard let provider = CGDataProvider(dataInfo: held.toOpaque(), data: s.baseAddress, size: s.bytesPerRow * h, releaseData: { info, _, _ in
            let surface = Unmanaged<IOSurface>.fromOpaque(info!).takeRetainedValue()
            surface.unlock(options: .readOnly, seed: nil)
        }), let space = CGColorSpace(name: CGColorSpace.sRGB) else {
            s.unlock(options: .readOnly, seed: nil)
            held.release()
            return nil
        }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: s.bytesPerRow, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
