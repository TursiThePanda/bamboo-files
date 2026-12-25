import AVFoundation
import CoreGraphics
import Foundation
import IOSurface
import PDFKit
import UniformTypeIdentifiers

/// PDFKit and AVFoundation work of the service (BAM-8 stage 3). Only this process parses the
/// bytes of PDFs and media. Like the pictures, the file arrives as a descriptor.
enum DocumentDecoding {
    static let largestPage = 16384
    /// The longest a media request may take; the app's own timeout is a little longer.
    static let timeLimit = 12.0

    /// A BGRA sRGB surface of the given size, drawn by `draw` (origin bottom left).
    static func surface(width: Int, height: Int, draw: (CGContext) -> Void) -> IOSurface? {
        guard width > 0, height > 0, width <= largestPage, height <= largestPage,
              let surface = IOSurface(properties: [
                .width: width, .height: height, .bytesPerElement: 4,
                .pixelFormat: 0x42475241 /* 'BGRA' */,
              ]) else { return nil }
        surface.lock(options: [], seed: nil)
        defer { surface.unlock(options: [], seed: nil) }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: surface.baseAddress, width: width, height: height,
                                  bitsPerComponent: 8, bytesPerRow: surface.bytesPerRow, space: space,
                                  bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        else { return nil }
        ctx.clear(CGRect(x: 0, y: 0, width: width, height: height))
        draw(ctx)
        return surface
    }

    private static func text(_ s: String?) -> String? {
        guard let s, !s.isEmpty else { return nil }
        return String(s.prefix(1000))
    }

    // MARK: PDF

    static func pdfInfo(_ file: FileHandle) -> Data? {
        guard let data = ImageDecoding.map(file), let doc = PDFDocument(data: data) else { return nil }
        defer { withExtendedLifetime(data) {} }
        var out: [String: Any] = [
            "pages": doc.pageCount, "major": doc.majorVersion, "minor": doc.minorVersion,
            "encrypted": doc.isEncrypted, "locked": doc.isLocked,
        ]
        let attrs = doc.documentAttributes ?? [:]
        for (key, name) in [(PDFDocumentAttribute.titleAttribute, "title"), (.authorAttribute, "author"),
                            (.creatorAttribute, "creator")] {
            if let v = text(attrs[key] as? String) { out[name] = v }
        }
        return try? PropertyListSerialization.data(fromPropertyList: out, format: .binary, options: 0)
    }

    /// The first page on white, at most `maxPixels` on the long side.
    static func pdfPage(_ file: FileHandle, maxPixels: Int) -> (IOSurface, Int, Int)? {
        guard let data = ImageDecoding.map(file), let doc = PDFDocument(data: data), !doc.isLocked,
              let page = doc.page(at: 0) else { return nil }
        defer { withExtendedLifetime(data) {} }
        let box = page.bounds(for: .cropBox)
        guard box.width.isFinite, box.height.isFinite, box.width >= 1, box.height >= 1 else { return nil }
        let scale = Double(min(maxPixels, largestPage)) / Double(max(box.width, box.height))
        let w = max(1, Int((Double(box.width) * scale).rounded())), h = max(1, Int((Double(box.height) * scale).rounded()))
        guard let s = surface(width: w, height: h, draw: { ctx in
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.scaleBy(x: CGFloat(w) / box.width, y: CGFloat(h) / box.height)
            ctx.translateBy(x: -box.minX, y: -box.minY)
            page.draw(with: .cropBox, to: ctx)
        }) else { return nil }
        return (s, w, h)
    }

    // MARK: Media

    /// Serves a file's bytes to AVFoundation under a made-up URL: the service has no path. The
    /// bytes come from `source`, a mapped file or (BAM-101) a stranger's file read in parts.
    /// Each request is served on its own thread, so one waiting for bytes never keeps another
    /// (or the cancel of one) from running; `stop()` ends all of them.
    final class Feeder: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
        let length: Int64
        let type: String
        /// At most `n` bytes from `offset`; nil when they cannot be had; never called outside 0..<length.
        private let source: @Sendable (Int64, Int) -> Data?
        private let lock = NSLock()
        private var stopped = false
        private let queue: DispatchQueue

        init(length: Int64, type: String, qos: DispatchQoS = .utility, source: @escaping @Sendable (Int64, Int) -> Data?) {
            self.length = length; self.type = type; self.source = source
            queue = DispatchQueue(label: "bamboo.feeder.serve", qos: qos, attributes: .concurrent)
        }

        /// A file on this Mac (mapped): someone waits for the answer, so it runs at user priority.
        convenience init(data: Data, type: String) {
            self.init(length: Int64(data.count), type: type, qos: .userInitiated) { offset, n in
                guard offset >= 0, offset < Int64(data.count), n > 0 else { return nil }
                let end = min(Int64(data.count), offset + Int64(n))
                return data.subdata(in: Int(offset)..<Int(end))
            }
        }

        func stop() { lock.lock(); stopped = true; lock.unlock() }
        var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopped }

        func resourceLoader(_ loader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
            if let info = request.contentInformationRequest {
                info.contentType = type
                info.contentLength = length
                info.isByteRangeAccessSupported = true
                info.isEntireLengthAvailableOnDemand = true
            }
            guard let r = request.dataRequest else { request.finishLoading(); return true }
            queue.async { self.serve(request, r) }
            return true
        }

        private func serve(_ request: AVAssetResourceLoadingRequest, _ r: AVAssetResourceLoadingDataRequest) {
            func fail() { if !request.isFinished { request.finishLoading(with: NSError(domain: "bamboo", code: 1)) } }
            var at = r.requestedOffset
            guard at >= 0, at <= length else { fail(); return }
            let (sum, overflow) = at.addingReportingOverflow(Int64(r.requestedLength))
            let end = r.requestsAllDataToEndOfResource ? length : (overflow ? length : min(length, sum))
            while at < end {
                if request.isCancelled || request.isFinished { return }
                if isStopped { fail(); return }
                let n = Int(min(end - at, Int64(RangedMedia.chunk)))
                guard let d = source(at, n), !d.isEmpty, d.count <= n else { fail(); return }
                if request.isCancelled || request.isFinished { return }
                r.respond(with: d)
                at += Int64(d.count)
            }
            if !request.isFinished { request.finishLoading() }
        }
    }

    /// Reads a video that lives elsewhere, through the app's `RangeSource` (BAM-101). It is
    /// the service's own guard, whatever the asker (AVFoundation, reading a stranger's file)
    /// wants: nothing outside 0..<size, no ask over `RangedMedia.chunk`, no more than
    /// `RangedMedia.maxBytes` and until `deadline` in all, and it gives up when the source does not
    /// answer in time or the connection to the app has ended (`isGone`), so nothing waits for ever.
    final class RangedReader: @unchecked Sendable {
        let source: RangeSource
        let size: Int64
        let deadline: Double
        let isGone: @Sendable () -> Bool
        private let lock = NSLock()
        private var taken = 0
        private var ended = false
        /// One ask of the source at a time; `lock` guards the rest.
        private let fetching = NSLock()
        private var blocks: [Int64: Data] = [:]
        private var order: [Int64] = []
        private var cached = 0
        /// The blocks of the read in hand (`lock` guards it): never dropped to make room, or
        /// `cut` would find a hole in what the read itself fetched.
        private var keep: (first: Int64, last: Int64)?

        init(source: RangeSource, size: Int64, seconds: Double, isGone: @escaping @Sendable () -> Bool) {
            self.source = source; self.size = size
            self.deadline = Double(DispatchTime.now().uptimeNanoseconds) / 1e9 + seconds
            self.isGone = isGone
        }

        private var now: Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }
        /// What really came from the source (not what was served from memory).
        var bytesTaken: Int { lock.lock(); defer { lock.unlock() }; return taken }

        private func blockLength(_ index: Int64) -> Int {
            Int(min(Int64(RangedMedia.block), size - index * Int64(RangedMedia.block)))
        }

        /// Whether the block is in memory whole (call with `lock` held).
        private func has(_ index: Int64) -> Bool { blocks[index]?.count == blockLength(index) }

        /// The bytes from `offset`, at most `n`, as many in a row as are in memory (`lock` held).
        private func cut(_ offset: Int64, _ n: Int) -> Data? {
            var out = Data()
            var at = offset
            let end = min(size, offset + Int64(n))
            while at < end {
                let index = at / Int64(RangedMedia.block)
                guard let b = blocks[index] else { break }
                let from = Int(at - index * Int64(RangedMedia.block))
                guard from < b.count else { break }
                let take = min(b.count - from, Int(end - at))
                out.append(b.subdata(in: from..<(from + take)))
                at += Int64(take)
            }
            return out.isEmpty ? nil : out
        }

        /// `lock` held.
        private func store(_ index: Int64, _ d: Data) {
            if let old = blocks[index] { cached -= old.count } else { order.append(index) }
            blocks[index] = d
            cached += d.count
            while cached > RangedMedia.cacheBytes,
                  let at = order.firstIndex(where: { i in i != index && !(keep.map { i >= $0.first && i <= $0.last } ?? false) }) {
                let oldest = order.remove(at: at)
                cached -= blocks.removeValue(forKey: oldest)?.count ?? 0
            }
        }

        /// AVFoundation asks for a few bytes at a time, often the same place again. The source is
        /// a phone, where every ask is a request of its own, so it is asked for whole aligned
        /// blocks (`RangedMedia.block`; a bigger read gets a bigger ask, up to `chunk`), which are
        /// kept for this video, up to `RangedMedia.cacheBytes`.
        func read(offset: Int64, length: Int) -> Data? {
            guard offset >= 0, offset < size, length > 0 else { return nil }
            fetching.lock(); defer { fetching.unlock() }
            let want = min(length, RangedMedia.chunk, Int(min(size - offset, Int64(Int.max))))
            let block = Int64(RangedMedia.block)
            let last = (offset + Int64(want) - 1) / block
            var index = offset / block
            lock.lock(); keep = (index, last); lock.unlock()
            defer { lock.lock(); keep = nil; lock.unlock() }
            while index <= last {
                lock.lock()
                if has(index) { lock.unlock(); index += 1; continue }
                // A run of missing blocks is asked for in one go (at most `chunk`).
                var run = index
                while run + 1 <= last, !has(run + 1), (run + 2 - index) * block <= Int64(RangedMedia.chunk) { run += 1 }
                lock.unlock()
                guard fetch(from: index, to: run) else { break }
                index = run + 1
            }
            lock.lock(); defer { lock.unlock() }
            return cut(offset, want)
        }

        /// Asks the source for blocks `first...last`; false when nothing more can be had.
        private func fetch(from first: Int64, to last: Int64) -> Bool {
            lock.lock()
            let room = RangedMedia.maxBytes - taken
            let dead = ended
            lock.unlock()
            let start = first * Int64(RangedMedia.block)
            let n = min(Int(min(size - start, (last - first + 1) * Int64(RangedMedia.block))), room)
            guard !dead, n > 0 else { return false }
            let sem = DispatchSemaphore(value: 0)
            let box = Box<Data>()
            source.read(offset: start, length: n) { box.set($0); sem.signal() }
            let limit = min(now + RangedMedia.askSeconds, deadline)
            while sem.wait(timeout: .now() + 0.25) == .timedOut {
                if isGone() || now >= limit {
                    lock.lock(); ended = true; lock.unlock()
                    return false
                }
            }
            guard let d = box.value, !d.isEmpty, d.count <= n else { return false }
            lock.lock(); defer { lock.unlock() }
            taken += d.count
            var at = 0
            var index = first
            while at < d.count {
                let piece = min(blockLength(index), d.count - at)
                store(index, d.subdata(in: at..<(at + piece)))
                at += piece
                index += 1
            }
            return true
        }
    }

    static func asset(_ file: FileHandle, typeHint: String) -> (AVURLAsset, Feeder)? {
        // A film is longer than any picture (#14). The pages are read only where they are asked for.
        guard let data = ImageDecoding.map(file, largest: 64 << 30) else { return nil }
        return asset(Feeder(data: data, type: feederType(typeHint)), typeHint: typeHint)
    }

    private static func feederType(_ typeHint: String) -> String {
        typeHint.isEmpty ? "public.mpeg-4" : String(typeHint.prefix(200))
    }

    static func asset(_ feeder: Feeder, typeHint: String) -> (AVURLAsset, Feeder)? {
        let ext = UTType(typeHint)?.preferredFilenameExtension ?? "mp4"
        let mime = UTType(typeHint)?.preferredMIMEType ?? "video/mp4"
        let asset = AVURLAsset(url: URL(string: "bamboo-fd://file.\(ext)")!, options: [AVURLAssetOverrideMIMETypeKey: mime])
        asset.resourceLoader.setDelegate(feeder, queue: DispatchQueue(label: "bamboo.feeder"))
        return (asset, feeder)
    }

    final class Box<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: T?
        var value: T? { lock.lock(); defer { lock.unlock() }; return stored }
        func set(_ v: T?) { lock.lock(); stored = v; lock.unlock() }
    }

    /// Runs async work to the end or `timeLimit`; nil on a timeout (the task is cancelled).
    static func wait<T: Sendable>(limit: Double = timeLimit, _ work: @escaping @Sendable () async -> T?) -> T? {
        let sem = DispatchSemaphore(value: 0)
        let box = Box<T>()
        let task = Task { box.set(await work()); sem.signal() }
        if sem.wait(timeout: .now() + limit) == .timedOut { task.cancel(); return nil }
        return box.value
    }

    static func mediaInfo(_ file: FileHandle, typeHint: String) -> Data? {
        guard let (asset, feeder) = asset(file, typeHint: typeHint) else { return nil }
        return wait { () async -> Data? in
            defer { withExtendedLifetime(feeder) {} }
            guard let duration = try? await asset.load(.duration) else { return nil }
            var out: [String: Any] = [:]
            if duration.isNumeric, duration.seconds.isFinite, duration.seconds > 0 { out["duration"] = duration.seconds }
            if let t = try? await asset.loadTracks(withMediaType: .video).first,
               let (size, fps, formats, rate) = try? await t.load(.naturalSize, .nominalFrameRate, .formatDescriptions, .estimatedDataRate) {
                var v: [String: Any] = ["width": Int(size.width), "height": Int(size.height), "fps": Double(fps), "rate": Double(rate)]
                if let f = formats.first { v["codec"] = Int(CMFormatDescriptionGetMediaSubType(f)) }
                out["video"] = v
            }
            if let t = try? await asset.loadTracks(withMediaType: .audio).first,
               let (formats, rate) = try? await t.load(.formatDescriptions, .estimatedDataRate) {
                var a: [String: Any] = ["rate": Double(rate)]
                if let f = formats.first {
                    a["codec"] = Int(CMFormatDescriptionGetMediaSubType(f))
                    if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(f)?.pointee {
                        a["sampleRate"] = asbd.mSampleRate
                        a["channels"] = Int(asbd.mChannelsPerFrame)
                    }
                }
                out["audio"] = a
            }
            if let metadata = try? await asset.load(.commonMetadata) {
                for (id, name) in [(AVMetadataIdentifier.commonIdentifierTitle, "title"),
                                   (.commonIdentifierArtist, "artist"), (.commonIdentifierAlbumName, "album")] {
                    if let item = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: id).first,
                       let v = text(try? await item.load(.stringValue)) { out[name] = v }
                }
            }
            guard !out.isEmpty else { return nil }
            return try? PropertyListSerialization.data(fromPropertyList: out, format: .binary, options: 0)
        }
    }

    /// A frame of the first video track (at one second, or the middle of a shorter clip), upright.
    static func mediaPoster(_ file: FileHandle, typeHint: String, maxPixels: Int) -> (IOSurface, Int, Int)? {
        guard let (asset, feeder) = asset(file, typeHint: typeHint) else { return nil }
        return poster(asset, feeder, maxPixels: maxPixels, limit: timeLimit)
    }

    /// BAM-101: the same for a video read in parts from `source` (see `RangedReader`). The
    /// feeder is stopped when this returns, so no request of AVFoundation keeps asking.
    static func mediaPoster(ranged source: RangeSource, size: Int64, typeHint: String, maxPixels: Int,
                            isGone: @escaping @Sendable () -> Bool) -> (IOSurface, Int, Int)? {
        guard size > 0 else { return nil }
        let reader = RangedReader(source: source, size: size, seconds: RangedMedia.seconds, isGone: isGone)
        let feeder = Feeder(length: size, type: feederType(typeHint)) { reader.read(offset: $0, length: $1) }
        defer { feeder.stop() }
        guard let (asset, _) = asset(feeder, typeHint: typeHint) else { return nil }
        return poster(asset, feeder, maxPixels: maxPixels, limit: RangedMedia.seconds)
    }

    private static func poster(_ asset: AVURLAsset, _ feeder: Feeder, maxPixels: Int, limit: Double) -> (IOSurface, Int, Int)? {
        struct Frame: @unchecked Sendable { let surface: IOSurface; let w: Int; let h: Int }
        let frame: Frame? = wait(limit: limit) { () async -> Frame? in
            defer { withExtendedLifetime(feeder) {} }
            guard let tracks = try? await asset.loadTracks(withMediaType: .video), !tracks.isEmpty,
                  let duration = try? await asset.load(.duration) else { return nil }
            let cap = CGFloat(min(maxPixels, largestPage))
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: cap, height: cap)
            generator.requestedTimeToleranceBefore = .positiveInfinity
            generator.requestedTimeToleranceAfter = .positiveInfinity
            let seconds = duration.isNumeric && duration.seconds.isFinite ? min(1, duration.seconds / 2) : 0
            guard let image = try? await generator.image(at: CMTime(seconds: max(0, seconds), preferredTimescale: 600)).image,
                  image.width > 0, image.height > 0, image.width <= largestPage, image.height <= largestPage,
                  let s = surface(width: image.width, height: image.height, draw: { ctx in
                      ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                  }) else { return nil }
            return Frame(surface: s, w: image.width, h: image.height)
        }
        guard let frame else { return nil }
        return (frame.surface, frame.w, frame.h)
    }
}
