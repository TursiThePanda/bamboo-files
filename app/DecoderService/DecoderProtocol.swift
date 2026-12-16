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
#if DECODER_TESTING
    /// Blocks a thread of the service for `seconds`, as a file that hangs the decoder would.
    /// Only in the test build of scripts/decoder-images.sh, never in the app.
    func stall(seconds: Int, reply: @escaping () -> Void)
#endif

    // Stage 2: pictures. The file arrives as a descriptor; nothing is opened by path.

    /// ImageIO's properties of the first picture as a binary property list (bounded), with the
    /// extra keys "bamboo.type" (UTI) and "bamboo.count" (pictures in the file). nil: not a picture.
    func imageInfo(of file: FileHandle, reply: @escaping (Data?) -> Void)
    /// The first picture upright, at most `maxPixels` on its long side, as a BGRA sRGB surface,
    /// with the picture's own stored size (width, height). `fromImageAlways` false lets an
    /// embedded thumbnail be used.
    func decodeImage(of file: FileHandle, maxPixels: Int, fromImageAlways: Bool,
                     reply: @escaping (IOSurface?, Int, Int) -> Void)

    /// All pictures of an animated file (GIF; also what ImageIO reports as several pictures with
    /// delays, such as animated PNG, WebP, HEICS), upright, at most `maxPixels` on the long side,
    /// as BGRA sRGB surfaces with each one's delay in seconds, and the picture's stored size
    /// (width, height). nil surfaces: not animated, or over the limits (`ImageDecoding.maxFrames`,
    /// `maxAnimationPixels`), or not decodable; the caller then keeps the first picture.
    func decodeAnimation(of file: FileHandle, maxPixels: Int,
                         reply: @escaping ([IOSurface]?, [NSNumber], Int, Int) -> Void)

    /// Writes the picture of `file` with EXIF orientation `orientation` (1 to 8) into `output`
    /// (a handle the app opened on its own temporary file), pixels untouched. The service checks
    /// the type itself (only formats ImageIO turns without decoding, one picture) and replies
    /// whether the whole file was written.
    func rotateImage(of file: FileHandle, to output: FileHandle, orientation: Int, reply: @escaping (Bool) -> Void)

    /// BAM-42: writes the first picture of `file` as `format` ("public.jpeg", "public.heic" or
    /// "public.png") into `output` (a handle the app opened on its own temporary file), upright,
    /// at most `maxPixels` on the long side (0: as it is, never enlarged). `quality` 0 to 1 is for
    /// JPEG and HEIC. `stripMetadata` leaves out EXIF, GPS and the rest. The service checks the
    /// type and the limits itself. Reply: 0 written, 1 failed, 2 skipped (animated, several pages
    /// or RAW: nothing is written).
    func convertImage(of file: FileHandle, to output: FileHandle, format: String, quality: Double,
                      maxPixels: Int, stripMetadata: Bool, reply: @escaping (Int) -> Void)

    // Stage 3: PDF and media.

    /// Page count, version, encryption and the title, author and creator of a PDF, as a binary
    /// property list with keys pages, major, minor, encrypted, locked, title, author, creator.
    /// nil: not a PDF.
    func pdfInfo(of file: FileHandle, reply: @escaping (Data?) -> Void)
    /// The first page of a PDF on white, at most `maxPixels` on the long side, as a BGRA sRGB
    /// surface, with its pixel size. nil: not a PDF, locked, or not drawable.
    func pdfPage(of file: FileHandle, maxPixels: Int, reply: @escaping (IOSurface?, Int, Int) -> Void)
    /// Duration, first video and audio track and tags of a media file as a binary property list
    /// (keys duration, video {width, height, fps, rate, codec}, audio {codec, rate, sampleRate,
    /// channels}, title, artist, album; codecs are four-character codes as numbers). `typeHint` is
    /// the file's UTI as the app knows it from the name. nil: not media the system can open.
    func mediaInfo(of file: FileHandle, typeHint: String, reply: @escaping (Data?) -> Void)
    /// A frame of the first video track, upright, at most `maxPixels` on the long side, as a
    /// BGRA sRGB surface with its pixel size. nil: no video track or not decodable.
    func mediaPoster(of file: FileHandle, typeHint: String, maxPixels: Int, reply: @escaping (IOSurface?, Int, Int) -> Void)
}

extension NSXPCInterface {
    /// The interface of the decoder with the classes the animation reply carries (arrays of
    /// surfaces and numbers); both ends build it the same way.
    static func decoder() -> NSXPCInterface {
        let i = NSXPCInterface(with: DecoderProtocol.self)
        let selector = #selector(DecoderProtocol.decodeAnimation(of:maxPixels:reply:))
        i.setClasses(NSSet(array: [NSArray.self, IOSurface.self]) as! Set<AnyHashable>, for: selector, argumentIndex: 0, ofReply: true)
        i.setClasses(NSSet(array: [NSArray.self, NSNumber.self]) as! Set<AnyHashable>, for: selector, argumentIndex: 1, ofReply: true)
        for sel in [#selector(DecoderProtocol.pdfPage(of:maxPixels:reply:)),
                    #selector(DecoderProtocol.mediaPoster(of:typeHint:maxPixels:reply:))] {
            i.setClasses(NSSet(array: [IOSurface.self]) as! Set<AnyHashable>, for: sel, argumentIndex: 0, ofReply: true)
        }
        return i
    }
}
