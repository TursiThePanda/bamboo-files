import Foundation
import IOSurface

/// What the app may ask the sandboxed decoder service. Spike (BAM-8 stage 1): no decoding yet,
/// only the three things the real protocol needs: a file descriptor in, an IOSurface out, a crash.
@objc protocol DecoderProtocol {
    /// Process id of the service and whether its sandbox refuses to open `probePath` (a file the app can read).
    func hello(probePath: String, reply: @escaping (Int32, Bool) -> Void)
    /// Reads `count` bytes from the passed handle: the service has no path, only the descriptor.
    func readHead(of file: FileHandle, count: Int, reply: @escaping (Data?) -> Void)
    /// A BGRA surface of the given size, filled by the service.
    func makeSurface(width: Int, height: Int, reply: @escaping (IOSurface?) -> Void)
    /// Kills the service the way a codec bug would.
    func crash()
    /// Blocks a thread of the service for `seconds`, as a file that hangs the decoder would.
    func stall(seconds: Int, reply: @escaping () -> Void)

    // Stage 2: pictures. The file arrives as a descriptor; nothing is opened by path.

    /// ImageIO's properties of the first picture as a binary property list (bounded), with the
    /// extra keys "bamboo.type" (UTI) and "bamboo.count" (pictures in the file). nil: not a picture.
    func imageInfo(of file: FileHandle, reply: @escaping (Data?) -> Void)
    /// The first picture upright, at most `maxPixels` on its long side, as a BGRA sRGB surface,
    /// with the picture's own stored size (width, height). `fromImageAlways` false lets an
    /// embedded thumbnail be used.
    func decodeImage(of file: FileHandle, maxPixels: Int, fromImageAlways: Bool,
                     reply: @escaping (IOSurface?, Int, Int) -> Void)

    /// Writes the picture of `file` with EXIF orientation `orientation` (1 to 8) into `output`
    /// (a handle the app opened on its own temporary file), pixels untouched. The service checks
    /// the type itself (only formats ImageIO turns without decoding, one picture) and replies
    /// whether the whole file was written.
    func rotateImage(of file: FileHandle, to output: FileHandle, orientation: Int, reply: @escaping (Bool) -> Void)
}
