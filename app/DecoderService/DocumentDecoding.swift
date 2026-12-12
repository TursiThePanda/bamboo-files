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

    /// Serves the mapped file to AVFoundation under a made-up URL: the service has no path.
    final class Feeder: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
        let data: Data
        let type: String
        init(data: Data, type: String) { self.data = data; self.type = type }

        func resourceLoader(_ loader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
            if let info = request.contentInformationRequest {
                info.contentType = type
                info.contentLength = Int64(data.count)
                info.isByteRangeAccessSupported = true
                info.isEntireLengthAvailableOnDemand = true
            }
            if let r = request.dataRequest {
                var at = Int(r.requestedOffset)
                guard at >= 0, at <= data.count else { request.finishLoading(with: NSError(domain: "bamboo", code: 1)); return true }
                let end = r.requestsAllDataToEndOfResource ? data.count : min(data.count, at + r.requestedLength)
                while at < end {
                    let n = min(end - at, 1 << 20)
                    r.respond(with: data.subdata(in: at..<(at + n)))
                    at += n
                }
            }
            request.finishLoading()
            return true
        }
    }

    static func asset(_ file: FileHandle, typeHint: String) -> (AVURLAsset, Feeder)? {
        guard let data = ImageDecoding.map(file) else { return nil }
        let feeder = Feeder(data: data, type: typeHint.isEmpty ? "public.mpeg-4" : String(typeHint.prefix(200)))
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
    static func wait<T: Sendable>(_ work: @escaping @Sendable () async -> T?) -> T? {
        let sem = DispatchSemaphore(value: 0)
        let box = Box<T>()
        let task = Task { box.set(await work()); sem.signal() }
        if sem.wait(timeout: .now() + timeLimit) == .timedOut { task.cancel(); return nil }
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
        struct Frame: @unchecked Sendable { let surface: IOSurface; let w: Int; let h: Int }
        let frame: Frame? = wait { () async -> Frame? in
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
