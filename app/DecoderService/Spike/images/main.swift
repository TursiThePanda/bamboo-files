import Foundation
import CoreGraphics
import ImageIO

// BAM-8 stage 2 check client (scripts/decoder-images.sh). Runs the app's real DecoderClient against
// the service: pictures given as arguments, then a garbage, an empty and a truncated file, then a
// crash of the service followed by one more picture. Not shipped.
func ms(_ t: UInt64) -> Double { Double(t) / 1e6 }
func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

nonisolated(unsafe) var failures = 0   // the spike runs on one thread
final class ManagedAtomicCounter: @unchecked Sendable {
    private let l = NSLock(); private var n = 0
    func add() { l.lock(); n += 1; l.unlock() }
    func set(_ v: Int) { l.lock(); n = v; l.unlock() }
    var value: Int { l.lock(); defer { l.unlock() }; return n }
}
func check(_ ok: Bool, _ what: String) { print(ok ? "ok   \(what)" : "FAIL \(what)"); if !ok { failures += 1 } }

let tmp = NSTemporaryDirectory() + "decoder-images-\(getpid())"
try? FileManager.default.createDirectory(atPath: tmp, withIntermediateDirectories: true)
let pictures = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }

for url in pictures {
    let t0 = now()
    let info = DecoderClient.imageInfo(url)
    let t1 = now()
    let big = DecoderClient.decodeImage(url, maxPixels: 4096)
    let t2 = now()
    let small = DecoderClient.decodeImage(url, maxPixels: 128, fromImageAlways: false)
    let t3 = now()
    print(String(format: "%@: info %.1f ms, decode<=4096 %.1f ms, thumb<=128 %.1f ms", url.lastPathComponent, ms(t1 - t0), ms(t2 - t1), ms(t3 - t2)))
    check(info?[kCGImagePropertyPixelWidth] != nil, "\(url.lastPathComponent): properties include the size")
    check(big != nil && max(big!.image.width, big!.image.height) <= 4096, "\(url.lastPathComponent): decoded within the limit")
    check(small != nil && max(small!.image.width, small!.image.height) <= 128, "\(url.lastPathComponent): thumbnail within the limit")
}

// Bad files must give nil, and the connection must stay usable.
let garbage = URL(fileURLWithPath: tmp + "/garbage.jpg")
try! Data((0..<4096).map { UInt8(($0 &* 31) & 0xff) }).write(to: garbage)
let empty = URL(fileURLWithPath: tmp + "/empty.png")
try! Data().write(to: empty)
check(DecoderClient.imageInfo(garbage) == nil, "garbage file: no properties")
check(DecoderClient.decodeImage(garbage, maxPixels: 512) == nil, "garbage file: no image")
check(DecoderClient.decodeImage(empty, maxPixels: 512) == nil, "empty file: no image")
check(DecoderClient.imageInfo(URL(fileURLWithPath: tmp + "/missing.jpg")) == nil, "missing file: no properties")
if let first = pictures.first, let data = try? Data(contentsOf: first), data.count > 64 {
    let cut = URL(fileURLWithPath: tmp + "/truncated" + (first.pathExtension.isEmpty ? "" : "." + first.pathExtension))
    try! data.prefix(data.count / 3).write(to: cut)
    _ = DecoderClient.decodeImage(cut, maxPixels: 512)   // may give a partial picture or nil; it must return
    check(true, "truncated file: returned")
    check(DecoderClient.imageInfo(first) != nil, "service still answers after the bad files")
}
// Rotation: the service writes the turned file into a handle the app opened; garbage is refused.
for pic in pictures {
    let out = URL(fileURLWithPath: tmp + "/turned-" + pic.lastPathComponent)
    let was = DecoderClient.imageInfo(pic)?[kCGImagePropertyOrientation] as? Int ?? 1
    if let t = DecoderClient.imageInfo(pic)?[DecoderClient.typeKey] as? String, ["public.jpeg", "public.heic", "public.png", "public.tiff", "com.adobe.photoshop-image"].contains(t) {
        let next = was == 6 ? 8 : 6
        check(DecoderClient.rotateImage(pic, to: out, orientation: next), "\(pic.lastPathComponent): rotate written")
        check((DecoderClient.imageInfo(out)?[kCGImagePropertyOrientation] as? Int) == next, "\(pic.lastPathComponent): turned file carries orientation \(next)")
    } else {
        check(!DecoderClient.rotateImage(pic, to: out, orientation: 6), "\(pic.lastPathComponent): not rotatable, refused")
    }
}
// BAM-34: a HEIC with more than one image (phones add gain maps, bursts) is still turned.
do {
    let space = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(data: nil, width: 64, height: 32, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
    let multi = URL(fileURLWithPath: tmp + "/multi.heic")
    if let d = CGImageDestinationCreateWithURL(multi as CFURL, "public.heic" as CFString, 2, nil) {
        CGImageDestinationAddImage(d, ctx.makeImage()!, nil)
        CGImageDestinationAddImage(d, ctx.makeImage()!, nil)
        if CGImageDestinationFinalize(d) {
            let multiOut = URL(fileURLWithPath: tmp + "/multi-out.heic")
            check(DecoderClient.rotateImage(multi, to: multiOut, orientation: 6), "two-image HEIC: rotate written")
            check((DecoderClient.imageInfo(multiOut)?[kCGImagePropertyOrientation] as? Int) == 6, "two-image HEIC: turned file carries orientation 6")
        }
    }
}
check(!DecoderClient.rotateImage(garbage,to: URL(fileURLWithPath: tmp + "/g-out"), orientation: 6), "garbage file: rotate refused")
// #124: the turned file holds the original, so Undo can give it back byte for byte. ImageIO drops a video
// stored behind a HEIC (a motion photo): such a picture is refused and stays as it was. In a JPEG the
// video stays.
func turnAndBack(_ source: URL, _ name: String, refused: Bool = false) {
    let file = URL(fileURLWithPath: tmp + "/back-" + name)
    guard let data = try? Data(contentsOf: source), (try? data.write(to: file)) != nil else { check(false, "\(name): copied"); return }
    let was = DecoderClient.imageInfo(file)?[kCGImagePropertyOrientation] as? Int ?? 1, next = was == 6 ? 8 : 6
    do {
        let t = now()
        let back = try PictureTurn.turn(file, isSame: { true }, write: { DecoderClient.rotateImage(file, to: $0, orientation: next) },
                                        looksRight: { (DecoderClient.imageInfo($0)?[kCGImagePropertyOrientation] as? Int) == next })
        let took = ms(now() - t)
        check(!refused && (DecoderClient.imageInfo(file)?[kCGImagePropertyOrientation] as? Int) == next, "\(name): turned (\(back.keptBytes) of \(data.count) bytes kept, \(Int(took)) ms)")
        check(try PictureTurn.restore(file, from: back, isSame: { true }) && (try? Data(contentsOf: file)) == data, "\(name): Undo gives the original byte for byte")
    } catch PictureTurn.Failure.wouldLose {
        check(refused && (try? Data(contentsOf: file)) == data, "\(name): refused, something would be lost; the file stays as it was")
    } catch { check(false, "\(name): \(error)") }
}
for pic in pictures { turnAndBack(pic, pic.lastPathComponent) }
for pic in pictures where ["jpg", "jpeg", "heic"].contains(pic.pathExtension.lowercased()) {
    guard var data = try? Data(contentsOf: pic) else { continue }
    let video = 3_000_000
    data.append(contentsOf: withUnsafeBytes(of: UInt32(video + 8).bigEndian) { Data($0) } + Data("mpvd".utf8) + Data(repeating: 0x5a, count: video))
    let motion = URL(fileURLWithPath: tmp + "/motion-" + pic.lastPathComponent)
    try? data.write(to: motion)
    turnAndBack(motion, motion.lastPathComponent, refused: pic.pathExtension.lowercased() == "heic")
}
// Convert Image… writes the same way.
if let pic = pictures.first {
    let png = URL(fileURLWithPath: tmp + "/converted.png"), jpg = URL(fileURLWithPath: tmp + "/converted.jpg")
    check(DecoderClient.convertImage(pic, to: png, format: "public.png", quality: 1, maxPixels: 100, stripMetadata: false) == 0
          && DecoderClient.decodeImage(png, maxPixels: 4096).map { max($0.width, $0.height) } == 100, "converted to PNG, 100 pixels")
    check(DecoderClient.convertImage(garbage, to: jpg, format: "public.jpeg", quality: 0.8, maxPixels: 0, stripMetadata: true) == 1, "garbage file: convert fails")
    check(DecoderClient.convertImage(pic, to: png, format: "public.png", quality: 1, maxPixels: 0, stripMetadata: false) == 1, "a taken name: convert never writes over it")
}
// Animated GIFs: all pictures with their delays; a file over the picture limit gives nil (the
// viewer then shows the first picture); a still GIF gives nil.
func makeGIF(frames: Int, size: Int, delay: Double, to path: String) -> URL {
    let url = URL(fileURLWithPath: path)
    let d = CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, frames, nil)!
    CGImageDestinationSetProperties(d, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
    let space = CGColorSpaceCreateDeviceRGB()
    for i in 0..<frames {
        let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red: CGFloat(i % 7) / 7, green: 0.5, blue: CGFloat(i % 5) / 5, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
        CGImageDestinationAddImage(d, ctx.makeImage()!, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary)
    }
    CGImageDestinationFinalize(d)
    return url
}
let gif = makeGIF(frames: 12, size: 64, delay: 0.1, to: tmp + "/anim.gif")
let anim = DecoderClient.decodeAnimation(gif, maxPixels: 4096)
check(anim?.frames.count == 12, "animated GIF: 12 pictures")
check(anim.map { $0.delays.allSatisfy { abs($0 - 0.1) < 0.001 } } == true, "animated GIF: delays kept")
check(anim?.width == 64 && anim?.height == 64, "animated GIF: stored size")
check(DecoderClient.decodeAnimation(gif, maxPixels: 16)?.frames.first?.width == 16, "animated GIF: scaled to the pixel limit")
check(DecoderClient.decodeAnimation(makeGIF(frames: 1, size: 64, delay: 0.1, to: tmp + "/still.gif"), maxPixels: 4096) == nil, "still GIF: no animation")
check(DecoderClient.decodeAnimation(makeGIF(frames: 1001, size: 4, delay: 0.1, to: tmp + "/many.gif"), maxPixels: 4096) == nil, "1001 pictures: over the limit, nil")
check(DecoderClient.decodeAnimation(makeGIF(frames: 5, size: 8000, delay: 0.1, to: tmp + "/big.gif"), maxPixels: 8000) == nil, "5 pictures of 64 Mpixel: over the pixel limit, nil")
check(DecoderClient.imageInfo(gif) != nil, "after the animation checks: service answers")

// A hung request: the call gives up, the connection is ended, and the service answers again at
// once, also after many stalls (they must not take all of its threads).
if let first = pictures.first {
    var t = now()
    check(!DecoderClient.stall(seconds: 30, timeout: 1), "stalled request: call gives up")
    check(DecoderClient.imageInfo(first) != nil, "after a timeout: next picture answers")
    check(ms(now() - t) < 3000, "after a timeout: answered within 3 s of the call (took \(Int(ms(now() - t))) ms)")
    for _ in 0..<8 { _ = DecoderClient.stall(seconds: 30, timeout: 0.3) }
    t = now()
    check(DecoderClient.imageInfo(first) != nil, "after 8 stalls: next picture answers")
    check(ms(now() - t) < 1000, "after 8 stalls: answered within 1 s (took \(Int(ms(now() - t))) ms)")
}
// #129: another call's timeout drops the connection while a rotate waits in the service. The rotate is
// tried again and answers; the first request still runs later. It must not write into the file the app
// has by then (in the app: the user's picture). The file is overwritten here to see a late write.
if let pic = pictures.first(where: { (DecoderClient.imageInfo($0)?[DecoderClient.typeKey] as? String) == "public.jpeg" }) {
    let out = URL(fileURLWithPath: tmp + "/late.jpg")
    let blocker = Thread { _ = DecoderClient.stall(seconds: 4, timeout: 1) }
    blocker.start()
    try? await Task.sleep(nanoseconds: 300_000_000)
    let t = now()
    check(DecoderClient.rotateImage(pic, to: out, orientation: 6), "rotate behind a stalled call: written by the second try")
    print("     answered after \(Int(ms(now() - t))) ms")
    if let h = try? FileHandle(forWritingTo: out) {   // the same file, not a new one
        try? h.truncate(atOffset: 0); try? h.write(contentsOf: Data("the user's picture".utf8)); try? h.close()
    }
    try? await Task.sleep(nanoseconds: 6_000_000_000)
    check((try? Data(contentsOf: out)) == Data("the user's picture".utf8), "rotate behind a stalled call: the late first try does not write into the file")
}
// BAM-31: a strip of thumbnails (60 at once) next to the picture the user opened must all
// answer.
if let first = pictures.first {
    // The strip as the app runs it: one Task per thumbnail, each through offMainBlocking (the
    // viewer's `.task { offMainBlocking { ImageFile.thumbnail } }`), next to the opened picture.
    // A ticker on the cooperative pool must keep running meanwhile: nothing there may block.
    let t = now()
    let burst = 60
    let okCount = ManagedAtomicCounter()
    let ticks = ManagedAtomicCounter()
    let stop = ManagedAtomicCounter()
    let ticker = Task.detached {
        while stop.value == 0 { ticks.add(); try? await Task.sleep(nanoseconds: 20_000_000) }
    }
    var mainOK = false
    await withTaskGroup(of: Int.self) { g in
        for _ in 0..<burst {
            g.addTask {
                let r = try? await offMainBlocking(qos: .utility) { DecoderClient.decodeImage(first, maxPixels: 128, fromImageAlways: false) != nil }
                return r == true ? 1 : 0
            }
        }
        g.addTask {
            let r = try? await offMainBlocking { DecoderClient.decodeImage(first, maxPixels: 4096) != nil }
            return r == true ? 100 : 0
        }
        for await v in g { if v == 100 { mainOK = true } else if v == 1 { okCount.add() } }
    }
    stop.add()
    _ = await ticker.value
    check(mainOK, "burst: the opened picture decodes while thumbnails run")
    check(okCount.value == burst, "burst: all \(burst) thumbnails came (\(okCount.value))")
    check(ms(now() - t) < 20000, "burst: done within 20 s (took \(Int(ms(now() - t))) ms)")
    // BAM-35: relative to the burst's length (a fast burst may end within 71 ms): one tick per 80 ms, 5 at most.
    let needTicks = min(5, max(1, Int(ms(now() - t)) / 80))
    check(ticks.value >= needTicks, "burst: the cooperative pool kept running (\(ticks.value) ticks, needed \(needTicks))")
}
// BAM-134: a folder of 200 cached phone thumbnails shown at once, on a cold service, next to other
// async work. The rows go through DecoderClient.thumbnail (what Thumbnails.phoneImage calls). The
// bug: they called the blocking decoder client on the cooperative pool, so every thread of it
// (one per core) waited for the service and no other async work in the app could run.
if let first = pictures.first {
    let killer = Process()
    killer.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
    // Only this probe's service (its path), never the decoder of a running Bamboo.
    killer.arguments = ["-f", NSRegularExpression.escapedPattern(for: Bundle.main.bundlePath + "/Contents/XPCServices/")]
    try? killer.run(); killer.waitUntilExit()   // a cold service
    let rows = 200
    let t = now()
    let came = ManagedAtomicCounter()
    let otherDone = ManagedAtomicCounter()
    let otherMs = ManagedAtomicCounter()
    await withTaskGroup(of: Void.self) { g in
        for _ in 0..<rows {
            g.addTask {
                if case .image? = try? await DecoderClient.thumbnail(first, maxPixels: 128) { came.add() }
            }
        }
        // Other async work, started after the rows queued: it must not wait for them.
        g.addTask {
            try? await Task.sleep(nanoseconds: 100_000_000)
            let start = now()
            let value = await Task.detached { 6 * 7 }.value
            try? await Task.sleep(nanoseconds: 50_000_000)
            if value == 42 { otherDone.add() }
            otherMs.set(Int(ms(now() - start)))
        }
        await g.waitForAll()
    }
    check(otherDone.value == 1, "200 cold thumbnails: other async work ran meanwhile")
    check(otherMs.value < 1000, "200 cold thumbnails: other async work finished within 1 s (took \(otherMs.value) ms)")
    check(came.value == rows, "200 cold thumbnails: all \(rows) came (\(came.value))")
    check(ms(now() - t) < 60000, "200 cold thumbnails: done within 60 s (took \(Int(ms(now() - t))) ms)")

    // Rows that scroll away leave the line: cancelled rows end at once, the others still come.
    let kept = ManagedAtomicCounter()
    let left = ManagedAtomicCounter()
    let t2 = now()
    await withTaskGroup(of: Void.self) { g in
        var rowTasks: [Task<Void, Never>] = []
        for i in 0..<100 {
            rowTasks.append(Task {
                do {
                    if case .image = try await DecoderClient.thumbnail(first, maxPixels: 128) { if i >= 50 { kept.add() } }
                } catch { left.add() }
            })
        }
        for task in rowTasks.prefix(50) { task.cancel() }
        for task in rowTasks { g.addTask { await task.value } }
        await g.waitForAll()
    }
    check(kept.value == 50, "cancelled rows: the other 50 thumbnails came (\(kept.value))")
    check(left.value >= 40, "cancelled rows: most left the line without a decode (\(left.value))")
    check(ms(now() - t2) < 30000, "cancelled rows: done within 30 s")

    // Other calls keep dropping the connection (a stall with a short timeout ends it): the valid
    // pictures still come. A row whose call lost its connection gets no verdict (.noAnswer) and is
    // asked again, as the app does when the row appears again; none may be taken for a non-picture.
    let stormCame = ManagedAtomicCounter()
    let stormBad = ManagedAtomicCounter()
    let stormDone = ManagedAtomicCounter()
    await withTaskGroup(of: Void.self) { g in
        for _ in 0..<60 {
            g.addTask {
                for _ in 0..<10 {
                    switch try? await DecoderClient.thumbnail(first, maxPixels: 128) {
                    case .image?: stormCame.add(); return
                    case .notAPicture?: stormBad.add(); return
                    default: try? await Task.sleep(nanoseconds: 100_000_000)
                    }
                }
            }
        }
        g.addTask {
            for _ in 0..<8 {
                _ = try? await offMainBlocking { DecoderClient.stall(seconds: 30, timeout: 0.3) }
            }
            stormDone.add()
        }
        await g.waitForAll()
    }
    check(stormDone.value == 1, "calls dropping the connection: the stalls ended")
    check(stormBad.value == 0, "calls dropping the connection: no valid picture taken for a non-picture")
    check(stormCame.value == 60, "calls dropping the connection: all 60 valid pictures came (\(stormCame.value))")

    // A file that cannot be opened gives no verdict (the cached file must not be deleted for it).
    let missing = URL(fileURLWithPath: tmp + "/missing.jpg")
    if case .noAnswer = DecoderClient.decodeImageChecked(missing, maxPixels: 128) { check(true, "a file that cannot be opened is no verdict") } else { check(false, "a file that cannot be opened is no verdict") }
}
try? FileManager.default.removeItem(atPath: tmp)
print(failures == 0 ? "ALL OK" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
