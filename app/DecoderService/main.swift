import Foundation
import IOSurface

final class Decoder: NSObject, DecoderProtocol, @unchecked Sendable {
    /// Set when the app's connection ends (it timed out, quit or crashed): reads of a video in
    /// parts stop waiting for the app.
    private let ended = NSLock()
    nonisolated(unsafe) private var connectionEnded = false
    func connectionGone() { ended.lock(); connectionEnded = true; ended.unlock() }
    var isConnectionGone: Bool { ended.lock(); defer { ended.unlock() }; return connectionEnded }

    func hello(probePath: String, reply: @escaping (Int32, Bool) -> Void) {
        let fd = open(probePath, O_RDONLY)
        if fd >= 0 { close(fd) }
        reply(getpid(), fd < 0)
    }

    func readHead(of file: FileHandle, count: Int, reply: @escaping (Data?) -> Void) {
        reply(try? file.read(upToCount: min(count, 1 << 20)))
    }

    func makeSurface(width: Int, height: Int, reply: @escaping (IOSurface?) -> Void) {
        guard width > 0, height > 0, width <= 16384, height <= 16384,
              let s = IOSurface(properties: [
                .width: width, .height: height, .bytesPerElement: 4,
                .pixelFormat: 0x42475241 /* 'BGRA' */,
              ]) else { reply(nil); return }
        s.lock(options: [], seed: nil)
        memset(s.baseAddress, 0x7f, s.allocationSize)
        s.unlock(options: [], seed: nil)
        reply(s)
    }

    func crash() { abort() }
#if DECODER_TESTING
    func stall(seconds: Int, reply: @escaping () -> Void) {
        let t = Watchdog.begin(); defer { Watchdog.end(t) }
        sleep(UInt32(max(0, min(seconds, 120)))); reply()
    }
#endif

    func imageInfo(of file: FileHandle, reply: @escaping (Data?) -> Void) {
        let t = Watchdog.begin(); defer { Watchdog.end(t) }
        reply(ImageDecoding.info(file))
    }

    func decodeImage(of file: FileHandle, maxPixels: Int, fromImageAlways: Bool,
                     reply: @escaping (IOSurface?, Int, Int) -> Void) {
        let t = Watchdog.begin(); defer { Watchdog.end(t) }
        guard maxPixels > 0, let r = ImageDecoding.decode(file, maxPixels: maxPixels, fromImageAlways: fromImageAlways)
        else { reply(nil, 0, 0); return }
        reply(r.0, r.1, r.2)
    }

    func decodeAnimation(of file: FileHandle, maxPixels: Int, reply: @escaping ([IOSurface]?, [NSNumber], Int, Int) -> Void) {
        let t = Watchdog.begin(); defer { Watchdog.end(t) }
        guard maxPixels > 0, let r = ImageDecoding.decodeAnimation(file, maxPixels: maxPixels) else { reply(nil, [], 0, 0); return }
        reply(r.surfaces, r.delays.map { NSNumber(value: $0) }, r.width, r.height)
    }

    func rotateImage(of file: FileHandle, to output: FileHandle, orientation: Int, reply: @escaping (Bool) -> Void) {
        let t = Watchdog.begin(); defer { Watchdog.end(t) }
        reply((1...8).contains(orientation) && ImageDecoding.rotate(file, to: output, orientation: orientation))
    }

    func convertImage(of file: FileHandle, to output: FileHandle, format: String, quality: Double,
                      maxPixels: Int, stripMetadata: Bool, reply: @escaping (Int) -> Void) {
        let t = Watchdog.begin(); defer { Watchdog.end(t) }
        reply(ImageDecoding.convert(file, to: output, format: format, quality: quality, maxPixels: maxPixels, stripMetadata: stripMetadata))
    }

    func pdfInfo(of file: FileHandle, reply: @escaping (Data?) -> Void) {
        let t = Watchdog.begin(); defer { Watchdog.end(t) }
        reply(DocumentDecoding.pdfInfo(file))
    }

    func pdfPage(of file: FileHandle, maxPixels: Int, reply: @escaping (IOSurface?, Int, Int) -> Void) {
        let t = Watchdog.begin(); defer { Watchdog.end(t) }
        guard maxPixels > 0, let r = DocumentDecoding.pdfPage(file, maxPixels: maxPixels) else { reply(nil, 0, 0); return }
        reply(r.0, r.1, r.2)
    }

    func mediaInfo(of file: FileHandle, typeHint: String, reply: @escaping (Data?) -> Void) {
        let t = Watchdog.begin(); defer { Watchdog.end(t) }
        reply(DocumentDecoding.mediaInfo(file, typeHint: typeHint))
    }

    func mediaPoster(of file: FileHandle, typeHint: String, maxPixels: Int, reply: @escaping (IOSurface?, Int, Int) -> Void) {
        let t = Watchdog.begin(); defer { Watchdog.end(t) }
        guard maxPixels > 0, let r = DocumentDecoding.mediaPoster(file, typeHint: typeHint, maxPixels: maxPixels) else { reply(nil, 0, 0); return }
        reply(r.0, r.1, r.2)
    }

    /// Not on the connection's queue: the work waits for answers of `source`, which arrive on that
    /// queue, and it would stop every other request of the app meanwhile.
    func mediaPoster(ranged source: RangeSource, size: Int64, typeHint: String, maxPixels: Int,
                     reply: @escaping (IOSurface?, Int, Int) -> Void) {
        struct Call: @unchecked Sendable { let source: RangeSource; let reply: (IOSurface?, Int, Int) -> Void }
        let call = Call(source: source, reply: reply)
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let t = Watchdog.begin(); defer { Watchdog.end(t) }
            guard maxPixels > 0, let r = DocumentDecoding.mediaPoster(ranged: call.source, size: size, typeHint: typeHint, maxPixels: maxPixels,
                                                                      isGone: { [self] in isConnectionGone })
            else { call.reply(nil, 0, 0); return }
            call.reply(r.0, r.1, r.2)
        }
    }
}

/// A request that never ends (a codec bug, a crafted file) holds a thread of this process, and the
/// app ending its connection does not free it. When one has run for `limit` seconds the service
/// exits, and launchd starts it clean at the next call. Callers in flight get an error and the
/// app tries them once more.
enum Watchdog {
    static let limit = 90.0
    private static let lock = NSLock()
    nonisolated(unsafe) private static var running: [Int: Double] = [:]
    nonisolated(unsafe) private static var serial = 0
    nonisolated(unsafe) private static var timer: DispatchSourceTimer?

    private static var now: Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }

    static func begin() -> Int {
        lock.lock(); defer { lock.unlock() }
        serial += 1
        running[serial] = now
        return serial
    }

    static func end(_ token: Int) {
        lock.lock(); running[token] = nil; lock.unlock()
    }

    static func start() {
        let t = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        t.schedule(deadline: .now() + 5, repeating: 5)
        t.setEventHandler {
            lock.lock()
            let oldest = running.values.min()
            lock.unlock()
            if let oldest, now - oldest > limit { exit(1) }
        }
        t.resume()
        timer = t
    }
}

final class Delegate: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        let decoder = Decoder()
        c.exportedInterface = .decoder()
        c.exportedObject = decoder
        c.invalidationHandler = { decoder.connectionGone() }
        c.interruptionHandler = { decoder.connectionGone() }
        c.resume()
        return true
    }
}

Watchdog.start()
let delegate = Delegate()
let listener = NSXPCListener.service()
listener.delegate = delegate
listener.resume()
