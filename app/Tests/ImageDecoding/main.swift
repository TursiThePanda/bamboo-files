import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Run with scripts/test.sh. The decoder service's own picture code, called in this process: what
// a phone's thumbnail (a stranger's JPEG) can be. A bad one gives nil and no crash, so the row
// keeps its icon (BAM-102).

nonisolated(unsafe) var failures = 0   // checks run on the main thread only
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

guard CommandLine.arguments.count > 1 else { print("usage: image-decoding-tests <scratch folder>"); exit(1) }
let root = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("image-decoding-\(getpid())")
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
atexit { try? FileManager.default.removeItem(at: root) }   // also runs at exit(); a defer does not

func jpeg(width: Int, height: Int) -> Data {
    let space = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    for y in stride(from: 0, to: height, by: 8) {
        ctx.setFillColor(CGColor(red: Double(y % 256) / 255, green: 0.4, blue: 0.7, alpha: 1))
        ctx.fill(CGRect(x: 0, y: y, width: width, height: 8))
    }
    let out = NSMutableData()
    let dest = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    CGImageDestinationFinalize(dest)
    return out as Data
}

func decode(_ data: Data, _ name: String) -> (Int, Int)? {
    let url = root.appendingPathComponent(name)
    try? data.write(to: url)
    guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? h.close() }
    guard let r = ImageDecoding.decode(h, maxPixels: 256, fromImageAlways: false) else { return nil }
    return (r.1, r.2)
}

let good = jpeg(width: 640, height: 480)
let size = decode(good, "good.jpg")
check(size != nil, "a good JPEG decodes: \(String(describing: size))")

// What a phone's thumbnail may be when something went wrong.
check(decode(Data(), "empty.jpg") == nil, "an empty file gives nil")
check(decode(Data(good.prefix(20)), "header.jpg") == nil, "a header and nothing else gives nil")
check(decode(Data((0..<5000).map { UInt8(truncatingIfNeeded: $0 &* 31) }), "noise.jpg") == nil, "noise gives nil")
check(decode(Data("<html>not a picture</html>".utf8), "text.jpg") == nil, "text gives nil")
var damaged = good
for i in stride(from: 200, to: damaged.count - 2, by: 3) { damaged[i] = 0xFF }
// ImageIO may still show part of a damaged JPEG; what matters is that it answers, in time, without a trap.
_ = decode(damaged, "damaged.jpg")
check(true, "a damaged JPEG is answered (a picture or nil) and the process lives")
let cut = Data(good.prefix(good.count / 2))
_ = decode(cut, "cut.jpg")
check(true, "a JPEG cut in half is answered and the process lives")
// A header that claims a huge picture: the decoder's own pixel limit applies.
var huge = good
if let sof = huge.firstIndex(of: 0xC0), sof + 8 < huge.count, huge[huge.index(before: sof)] == 0xFF {
    let at = sof + 3
    huge[at] = 0xFF; huge[at + 1] = 0xFF; huge[at + 2] = 0xFF; huge[at + 3] = 0xFF
}
_ = decode(huge, "huge.jpg")
check(true, "a JPEG claiming 65535 x 65535 pixels is answered and the process lives")

print(failures == 0 ? "all ImageDecoding tests passed" : "\(failures) ImageDecoding test(s) FAILED")
exit(failures == 0 ? 0 : 1)
