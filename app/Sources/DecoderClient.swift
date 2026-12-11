import Foundation
import CoreGraphics
import IOSurface
import ImageIO

/// The app's side of "Bamboo Decoder.xpc" (DESIGN.md "Sandboxed decoder service"). Untrusted
/// pictures are parsed there, in a sandbox that has no path to open, only the descriptor passed
/// here. A crash or a hang of the service gives nil, never takes the app with it.
/// The calls block, so call them off the main thread (ImageFile's callers already do).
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
        let c = NSXPCConnection(serviceName: "cz.red-panda.bamboo.decoder")
        c.remoteObjectInterface = NSXPCInterface(with: DecoderProtocol.self)
        c.invalidationHandler = {
            state.lock(); shared = nil; state.unlock()
        }
        c.resume()
        shared = c
        return c
    }

    /// One call; nil when the service fails, is killed or does not answer within `timeout` seconds.
    private static func call<T: Sendable>(timeout: Double, _ body: (DecoderProtocol, @escaping @Sendable (T?) -> Void) -> Void) -> T? {
        let sem = DispatchSemaphore(value: 0)
        let box = Box<T>()
        let proxy = connection().remoteObjectProxyWithErrorHandler { _ in sem.signal() } as? DecoderProtocol
        guard let proxy else { return nil }
        body(proxy) { value in
            if let value { box.set(value) }
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + timeout)
        return box.value
    }

    /// A read-only handle on a regular file: never a pipe or a device (opening those could block
    /// or have effects), and the size is capped as the service caps it.
    private static func open(_ url: URL) -> FileHandle? {
        let fd = Darwin.open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size > 0, st.st_size <= (2 << 30) else {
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
        guard let file = open(url) else { return nil }
        struct Result: @unchecked Sendable { let surface: IOSurface; let w: Int; let h: Int }
        let r: Result? = call(timeout: 10) { p, done in
            p.decodeImage(of: file, maxPixels: maxPixels, fromImageAlways: fromImageAlways) { s, w, h in
                done(s.map { Result(surface: $0, w: w, h: h) })
            }
        }
        withExtendedLifetime(file) {}
        guard let r, let image = cgImage(r.surface) else { return nil }
        return (image, r.w, r.h)
    }

    /// Has the service write `url`'s picture with `orientation` into `output` (a file the app
    /// made); true when it reports the whole file written.
    nonisolated static func rotateImage(_ url: URL, to output: URL, orientation: Int) -> Bool {
        guard let file = open(url) else { return false }
        let fd = Darwin.open(output.path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { return false }
        let out = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let ok: Bool? = call(timeout: 60) { p, done in p.rotateImage(of: file, to: out, orientation: orientation) { done($0) } }
        withExtendedLifetime(file) {}
        withExtendedLifetime(out) {}
        return ok == true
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
