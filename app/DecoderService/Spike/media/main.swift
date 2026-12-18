import Foundation
import CoreGraphics

// BAM-8 stage 3 check client (scripts/decoder-media.sh). Runs the app's real DecoderClient against
// the service: the PDFs, audio and video files given as arguments, then garbage files, and a
// check that the service still answers. Not shipped.
func ms(_ t: UInt64) -> Double { Double(t) / 1e6 }
func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

nonisolated(unsafe) var failures = 0   // the spike runs on one thread
func check(_ ok: Bool, _ what: String) { print(ok ? "ok   \(what)" : "FAIL \(what)"); if !ok { failures += 1 } }

let tmp = NSTemporaryDirectory() + "decoder-media-\(getpid())"
try? FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)

for path in CommandLine.arguments.dropFirst() {
    let url = URL(fileURLWithPath: path)
    let name = url.lastPathComponent
    if url.pathExtension.lowercased() == "pdf" {
        let t0 = now()
        let info = DecoderClient.pdfInfo(url)
        let t1 = now()
        let page = DecoderClient.pdfPage(url, maxPixels: 800)
        let t2 = now()
        print(String(format: "%@: info %.1f ms, page %.1f ms", name, ms(t1 - t0), ms(t2 - t1)))
        check((info?["pages"] as? Int ?? 0) > 0, "\(name): page count")
        check(page != nil && max(page!.width, page!.height) <= 800 && max(page!.width, page!.height) > 100, "\(name): page rendered within the limit")
    } else {
        let hint = UTTypeHint.of(url)
        let t0 = now()
        let info = DecoderClient.mediaInfo(url, typeHint: hint)
        let t1 = now()
        let poster = DecoderClient.mediaPoster(url, typeHint: hint, maxPixels: 640)
        let t2 = now()
        print(String(format: "%@ (%@): info %.1f ms, poster %.1f ms", name, hint, ms(t1 - t0), ms(t2 - t1)))
        check((info?["duration"] as? Double ?? 0) > 0, "\(name): duration")
        print("     ", info ?? [:])
        if info?["video"] != nil {
            check(poster != nil && max(poster!.width, poster!.height) <= 640, "\(name): poster within the limit")
        } else {
            check(poster == nil, "\(name): no poster for audio")
        }
    }
}

// Bad files give nil, and the connection stays usable.
let garbagePDF = URL(fileURLWithPath: tmp + "/garbage.pdf")
try! Data((0..<4096).map { UInt8(($0 &* 31) & 0xff) }).write(to: garbagePDF)
let garbageMov = URL(fileURLWithPath: tmp + "/garbage.mov")
try! Data((0..<65536).map { UInt8(($0 &* 17) & 0xff) }).write(to: garbageMov)
let empty = URL(fileURLWithPath: tmp + "/empty.mp4")
try! Data().write(to: empty)
check(DecoderClient.pdfInfo(garbagePDF) == nil, "garbage PDF: no info")
check(DecoderClient.pdfPage(garbagePDF, maxPixels: 400) == nil, "garbage PDF: no page")
check(DecoderClient.mediaInfo(garbageMov, typeHint: "com.apple.quicktime-movie") == nil, "garbage movie: no info")
check(DecoderClient.mediaPoster(garbageMov, typeHint: "com.apple.quicktime-movie", maxPixels: 400) == nil, "garbage movie: no poster")
check(DecoderClient.mediaInfo(empty, typeHint: "public.mpeg-4") == nil, "empty file: no info")
check(DecoderClient.mediaInfo(URL(fileURLWithPath: tmp + "/missing.mp4"), typeHint: "public.mpeg-4") == nil, "missing file: no info")
if let first = CommandLine.arguments.dropFirst().first {
    let url = URL(fileURLWithPath: first)
    let again = url.pathExtension.lowercased() == "pdf" ? DecoderClient.pdfInfo(url) : DecoderClient.mediaInfo(url, typeHint: UTTypeHint.of(url))
    check(again != nil, "service still answers after the bad files")
}
print(failures == 0 ? "all checks passed" : "\(failures) check(s) failed")
exit(failures == 0 ? 0 : 1)
