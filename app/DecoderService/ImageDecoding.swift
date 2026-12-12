import Foundation
import ImageIO
import IOSurface
import CoreGraphics

/// ImageIO work of the service (BAM-8 stage 2). Only this process parses the bytes.
enum ImageDecoding {
    static let largestDecode = 16384
    static let largestFile = 2 << 30

    /// The file's bytes mapped read-only; the service has a descriptor, not a path.
    static func map(_ file: FileHandle) -> Data? {
        var st = stat()
        guard fstat(file.fileDescriptor, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size > 0, st.st_size <= largestFile else { return nil }
        let size = Int(st.st_size)
        guard let p = mmap(nil, size, PROT_READ, MAP_PRIVATE, file.fileDescriptor, 0), p != MAP_FAILED else { return nil }
        return Data(bytesNoCopy: p, count: size, deallocator: .unmap)
    }

    /// The source and the mapped bytes it reads; keep the Data alive while the source is used.
    static func open(_ file: FileHandle) -> (source: CGImageSource, data: Data)? {
        guard let data = map(file),
              let s = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return (s, data)
    }

    /// Only property-list types, bounded: the app need not trust the shape of the reply.
    static func plain(_ value: Any, depth: Int = 0, budget: inout Int) -> Any? {
        budget -= 1
        if budget < 0 || depth > 5 { return nil }
        switch value {
        case let s as String: return String(s.prefix(1000))
        case let n as NSNumber: return n
        case let a as [Any]:
            return a.prefix(256).compactMap { plain($0, depth: depth + 1, budget: &budget) }
        case let d as [AnyHashable: Any]:
            var out: [String: Any] = [:]
            for (k, v) in d.prefix(256) {
                guard let key = k as? String, let clean = plain(v, depth: depth + 1, budget: &budget) else { continue }
                out[String(key.prefix(200))] = clean
            }
            return out
        default: return nil
        }
    }

    static func info(_ file: FileHandle) -> Data? {
        guard let opened = open(file) else { return nil }
        let source = opened.source
        guard let type = CGImageSourceGetType(source) as String?,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else { return nil }
        var budget = 4000
        guard var clean = plain(props, budget: &budget) as? [String: Any] else { return nil }
        clean["bamboo.type"] = type
        clean["bamboo.count"] = CGImageSourceGetCount(source)
        withExtendedLifetime(opened.data) {}
        return try? PropertyListSerialization.data(fromPropertyList: clean, format: .binary, options: 0)
    }

    static func decode(_ file: FileHandle, maxPixels: Int, fromImageAlways: Bool) -> (IOSurface, Int, Int)? {
        guard let opened = open(file) else { return nil }
        defer { withExtendedLifetime(opened.data) {} }
        let source = opened.source
        let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let w = p?[kCGImagePropertyPixelWidth] as? Int ?? 0, h = p?[kCGImagePropertyPixelHeight] as? Int ?? 0
        guard w <= largestDecode, h <= largestDecode else { return nil }
        let longest = max(w, h)
        let cap = min(maxPixels, largestDecode)
        let options: [CFString: Any] = [
            fromImageAlways ? kCGImageSourceCreateThumbnailFromImageAlways : kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longest > 0 ? min(longest, cap) : cap,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              image.width > 0, image.height > 0, image.width <= largestDecode, image.height <= largestDecode,
              let surface = IOSurface(properties: [
                .width: image.width, .height: image.height, .bytesPerElement: 4,
                .pixelFormat: 0x42475241 /* 'BGRA' */,
              ]) else { return nil }
        surface.lock(options: [], seed: nil)
        defer { surface.unlock(options: [], seed: nil) }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: surface.baseAddress, width: image.width, height: image.height,
                                  bitsPerComponent: 8, bytesPerRow: surface.bytesPerRow, space: space,
                                  bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        else { return nil }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        ctx.clear(rect)
        ctx.draw(image, in: rect)
        return (surface, w > 0 ? w : image.width, h > 0 ? h : image.height)
    }

    static let maxFrames = 1000
    /// Pixels of all pictures together, 256 million = 1 GB in BGRA.
    static let maxAnimationPixels = 256 << 20

    /// The delay of picture `i` in seconds, from the dictionary of whichever format ImageIO
    /// reports it in; nil when the picture has none (a plain multi-picture file, such as a
    /// multi-page TIFF or a burst HEIC).
    static func delay(_ source: CGImageSource, _ i: Int) -> Double? {
        guard let p = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any] else { return nil }
        let keys: [(CFString, CFString, CFString)] = [
            (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime),
            (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime),
            (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPDelayTime),
            (kCGImagePropertyHEICSDictionary, kCGImagePropertyHEICSUnclampedDelayTime, kCGImagePropertyHEICSDelayTime),
        ]
        for (dictionary, unclamped, clamped) in keys {
            guard let d = p[dictionary] as? [CFString: Any] else { continue }
            if let t = (d[unclamped] as? Double) ?? (d[clamped] as? Double) { return t }
        }
        return nil
    }

    /// Every picture of an animated file, within the limits (count, total pixels); nil otherwise.
    /// Pictures are upright, scaled so the long side is at most `maxPixels`.
    static func decodeAnimation(_ file: FileHandle, maxPixels: Int) -> (surfaces: [IOSurface], delays: [Double], width: Int, height: Int)? {
        guard let opened = open(file) else { return nil }
        defer { withExtendedLifetime(opened.data) {} }
        let source = opened.source
        let count = CGImageSourceGetCount(source)
        guard count > 1, count <= maxFrames, delay(source, 0) != nil,
              let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w <= largestDecode, h <= largestDecode else { return nil }
        let longest = max(w, h)
        let cap = min(longest, maxPixels, largestDecode)
        // The size every picture is made at, and the limit on all of them together, before any is decoded.
        let scale = Double(cap) / Double(longest)
        let fw = max(1, Int((Double(w) * scale).rounded())), fh = max(1, Int((Double(h) * scale).rounded()))
        guard fw * fh <= maxAnimationPixels / count else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: cap,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        var surfaces: [IOSurface] = [], delays: [Double] = []
        var total = 0
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        for i in 0..<count {
            guard let d = delay(source, i),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, i, options as CFDictionary),
                  image.width > 0, image.height > 0, image.width <= largestDecode, image.height <= largestDecode else { return nil }
            total += image.width * image.height
            guard total <= maxAnimationPixels,
                  let surface = IOSurface(properties: [
                    .width: image.width, .height: image.height, .bytesPerElement: 4,
                    .pixelFormat: 0x42475241 /* 'BGRA' */,
                  ]) else { return nil }
            surface.lock(options: [], seed: nil)
            let drawn: Bool
            if let ctx = CGContext(data: surface.baseAddress, width: image.width, height: image.height,
                                   bitsPerComponent: 8, bytesPerRow: surface.bytesPerRow, space: space,
                                   bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) {
                let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
                ctx.clear(rect)
                ctx.draw(image, in: rect)
                drawn = true
            } else { drawn = false }
            surface.unlock(options: [], seed: nil)
            guard drawn else { return nil }
            surfaces.append(surface)
            delays.append(d)
        }
        return (surfaces, delays, w, h)
    }

    /// ImageIO can write a new orientation into these without decoding the pixels.
    static let rotatable: Set<String> = ["public.jpeg", "public.heic", "public.heif", "public.png",
                                         "public.tiff", "com.adobe.photoshop-image"]

    static func rotate(_ file: FileHandle, to output: FileHandle, orientation: Int) -> Bool {
        guard let opened = open(file), let type = CGImageSourceGetType(opened.source), rotatable.contains(type as String) else { return false }
        defer { withExtendedLifetime(opened.data) {} }
        // A picture with several frames would lose them (APNG, TIFF pages). HEIC and HEIF are the
        // exception: phones store a gain map, a depth map or a burst as further images of the file,
        // ImageIO counts them, and the copy keeps them (BAM-34: 0.7.0 refused those photos).
        let several = ["public.heic", "public.heif"].contains(type as String)
        guard several || CGImageSourceGetCount(opened.source) == 1 else { return false }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type, 1, nil) else { return false }
        let options: [CFString: Any] = [kCGImageDestinationOrientation: orientation]
        var error: Unmanaged<CFError>?
        guard CGImageDestinationCopyImageSource(destination, opened.source, options as CFDictionary, &error),
              data.length > 0 else {
            NSLog("Bamboo Decoder: rotate of %@ failed: %@", type as String, String(describing: error?.takeRetainedValue()))
            return false
        }
        var st = stat()
        guard fstat(output.fileDescriptor, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return false }
        do {
            try output.truncate(atOffset: 0)
            try output.write(contentsOf: data as Data)
            try output.synchronize()
            return true
        } catch { return false }
    }
}
