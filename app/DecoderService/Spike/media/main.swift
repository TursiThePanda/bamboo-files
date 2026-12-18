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
            // BAM-101: the same frame from parts, the way a phone's video is read.
            if let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
                let log = Log()
                let t3 = now()
                let jpeg = DecoderClient.rangedPosterJPEG(size: Int64(data.count), typeHint: hint, maxPixels: 512) { offset, length in
                    log.add(offset, length, data.count)
                    guard offset >= 0, offset < Int64(data.count) else { return Data() }
                    return data.subdata(in: Int(offset)..<min(data.count, Int(offset) + length))
                }
                let t4 = now()
                print(String(format: "%@: ranged poster %.1f ms, %d reads, %d bytes of %d, last read at %d", name, ms(t4 - t3), log.reads, log.bytes, data.count, log.lastOffset))
                check(jpeg != nil, "\(name): ranged poster")
                check(log.outside == 0, "\(name): the service asked only inside the file (\(log.outside) outside)")
                check(log.longest <= RangedMedia.chunk, "\(name): no ask over \(RangedMedia.chunk) bytes (\(log.longest))")
                check(log.bytes <= RangedMedia.maxBytes, "\(name): within the byte limit")
                check(log.reads <= 16, "\(name): few reads of the phone (\(log.reads), aimed at about 10)")
                // While a poster is taken from a slow source, the service must answer another request.
                let slow = Log()
                let box = Atomic()
                let worker = Thread {
                    _ = DecoderClient.rangedPosterJPEG(size: Int64(data.count), typeHint: hint, maxPixels: 512) { offset, length in
                        slow.add(offset, length, data.count)
                        Thread.sleep(forTimeInterval: 0.4)
                        guard offset >= 0, offset < Int64(data.count) else { return Data() }
                        return data.subdata(in: Int(offset)..<min(data.count, Int(offset) + length))
                    }
                    box.finish()
                }
                worker.start()
                while slow.reads == 0, !box.done { Thread.sleep(forTimeInterval: 0.02) }
                let t5 = now()
                let other = DecoderClient.mediaInfo(url, typeHint: hint)
                let t6 = now()
                let stillReading = !box.done
                check(other != nil && ms(t6 - t5) < 5000, String(format: "%@: another request answered in %.0f ms during the poster", name, ms(t6 - t5)))
                check(stillReading || slow.reads <= 2, "\(name): the poster was still being read meanwhile")
                while !box.done { Thread.sleep(forTimeInterval: 0.05) }
            }
        } else {
            check(poster == nil, "\(name): no poster for audio")
        }
    }
}

final class Atomic: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var done: Bool { lock.lock(); defer { lock.unlock() }; return flag }
    func finish() { lock.lock(); flag = true; lock.unlock() }
}

final class Log: @unchecked Sendable {
    private let lock = NSLock()
    private var counts = (reads: 0, bytes: 0, outside: 0, longest: 0, lastOffset: 0)
    var reads: Int { lock.lock(); defer { lock.unlock() }; return counts.reads }
    var bytes: Int { lock.lock(); defer { lock.unlock() }; return counts.bytes }
    var outside: Int { lock.lock(); defer { lock.unlock() }; return counts.outside }
    var longest: Int { lock.lock(); defer { lock.unlock() }; return counts.longest }
    var lastOffset: Int { lock.lock(); defer { lock.unlock() }; return counts.lastOffset }
    func add(_ offset: Int64, _ length: Int, _ size: Int) {
        lock.lock(); defer { lock.unlock() }
        counts.reads += 1; counts.bytes += length; counts.longest = max(counts.longest, length); counts.lastOffset = Int(offset)
        if offset < 0 || offset >= Int64(size) || length <= 0 || offset + Int64(length) > Int64(size) { counts.outside += 1 }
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
check(DecoderClient.rangedPosterJPEG(size: 65536, typeHint: "com.apple.quicktime-movie", maxPixels: 400) { _, _ in nil } == nil, "a source that gives nothing: no poster")
check(DecoderClient.rangedPosterJPEG(size: 65536, typeHint: "com.apple.quicktime-movie", maxPixels: 400) { o, n in o >= 0 && o < 65536 ? Data(count: min(n, 65536 - Int(o))) : Data() } == nil, "garbage from a source: no poster")
check(DecoderClient.mediaInfo(empty, typeHint: "public.mpeg-4") == nil, "empty file: no info")
check(DecoderClient.mediaInfo(URL(fileURLWithPath: tmp + "/missing.mp4"), typeHint: "public.mpeg-4") == nil, "missing file: no info")
if let first = CommandLine.arguments.dropFirst().first {
    let url = URL(fileURLWithPath: first)
    let again = url.pathExtension.lowercased() == "pdf" ? DecoderClient.pdfInfo(url) : DecoderClient.mediaInfo(url, typeHint: UTTypeHint.of(url))
    check(again != nil, "service still answers after the bad files")
}
print(failures == 0 ? "all checks passed" : "\(failures) check(s) failed")
exit(failures == 0 ? 0 : 1)
