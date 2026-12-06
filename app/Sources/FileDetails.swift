import AVFoundation
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// What a file says about itself beyond its name and dates: EXIF of a photo, length and codec of
/// a video, pages of a PDF, version of an app, lines of a text file. Read off the main thread, for
/// local files only (a server file would first have to be downloaded).
struct DetailRow: Hashable, Sendable {
    var label: String
    var value: String
    /// Opens on click, for example a map for GPS coordinates.
    var link: URL?
}

struct DetailGroup: Hashable, Sendable {
    var title: String
    var rows: [DetailRow]
}

enum FileDetails {
    /// Text files larger than this are not read for line counts.
    private static let textLimit = 8 << 20

    static func load(_ url: URL, isPackage: Bool) async -> DetailGroup? {
        guard url.isFileURL else { return nil }
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
        if isPackage, type?.conforms(to: .application) == true { return app(url) }
        guard let type else { return nil }
        if type.conforms(to: .image) { return image(url) }
        if type.conforms(to: .audiovisualContent) { return await media(url, video: !type.conforms(to: .audio)) }
        if type.conforms(to: .pdf) { return pdf(url) }
        if type.conforms(to: .text) { return text(url) }
        return nil
    }

    // MARK: Image

    private static func image(_ url: URL) -> DetailGroup? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
        var rows: [DetailRow] = []
        func add(_ label: String, _ value: String?) { if let value, !value.isEmpty { rows.append(DetailRow(label: label, value: value)) } }

        if let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int {
            add(String(localized: "Dimensions"), "\(w) × \(h)")
        }
        if let dpi = p[kCGImagePropertyDPIWidth] as? Double { add(String(localized: "Resolution"), "\(Int(dpi.rounded())) dpi") }
        let model = p[kCGImagePropertyColorModel] as? String
        let profile = p[kCGImagePropertyProfileName] as? String
        add(String(localized: "Colour"), [model, profile].compactMap { $0 }.joined(separator: ", "))
        if let depth = p[kCGImagePropertyDepth] as? Int { add(String(localized: "Bit depth"), "\(depth)") }

        let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let make = (tiff[kCGImagePropertyTIFFMake] as? String)?.trimmingCharacters(in: .whitespaces)
        var camera = (tiff[kCGImagePropertyTIFFModel] as? String)?.trimmingCharacters(in: .whitespaces)
        // Most makers repeat their name in the model ("Canon EOS R6"); add it only when missing.
        if let make, let model = camera, !model.lowercased().hasPrefix(make.lowercased().components(separatedBy: " ")[0]) {
            camera = "\(make) \(model)"
        }
        add(String(localized: "Camera"), camera ?? make)
        add(String(localized: "Lens"), exif[kCGImagePropertyExifLensModel] as? String)
        if let taken = exif[kCGImagePropertyExifDateTimeOriginal] as? String, let date = exifDate.date(from: taken) {
            add(String(localized: "Taken"), Format.date.string(from: date))
        }
        if let t = exif[kCGImagePropertyExifExposureTime] as? Double, t > 0 {
            add(String(localized: "Exposure"), t < 1 ? "1/\(Int((1 / t).rounded())) s" : "\(t.formatted()) s")
        }
        if let f = exif[kCGImagePropertyExifFNumber] as? Double { add(String(localized: "Aperture"), "f/\(f.formatted())") }
        if let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first { add("ISO", "\(iso)") }
        if let focal = exif[kCGImagePropertyExifFocalLength] as? Double {
            var text = "\(focal.formatted()) mm"
            if let full = exif[kCGImagePropertyExifFocalLenIn35mmFilm] as? Int, full > 0, Double(full) != focal.rounded() {
                text += " " + String(localized: "(\(full) mm full frame)", comment: "35 mm equivalent focal length; %lld is millimetres")
            }
            add(String(localized: "Focal length"), text)
        }
        if let flash = exif[kCGImagePropertyExifFlash] as? Int {
            add(String(localized: "Flash"), flash & 1 == 1 ? String(localized: "Fired") : String(localized: "Did not fire"))
        }
        add(String(localized: "Software"), tiff[kCGImagePropertyTIFFSoftware] as? String)

        if let gps = p[kCGImagePropertyGPSDictionary] as? [CFString: Any],
           var lat = gps[kCGImagePropertyGPSLatitude] as? Double, var lon = gps[kCGImagePropertyGPSLongitude] as? Double {
            if (gps[kCGImagePropertyGPSLatitudeRef] as? String) == "S" { lat = -lat }
            if (gps[kCGImagePropertyGPSLongitudeRef] as? String) == "W" { lon = -lon }
            let place = String(format: "%.5f, %.5f", lat, lon)
            let map = URL(string: "https://maps.apple.com/?ll=\(lat),\(lon)&q=\(lat),\(lon)")
            rows.append(DetailRow(label: String(localized: "Location"), value: place, link: map))
            if let alt = gps[kCGImagePropertyGPSAltitude] as? Double {
                add(String(localized: "Altitude"), "\(Int(alt.rounded())) m")
            }
        }
        return rows.isEmpty ? nil : DetailGroup(title: String(localized: "Image"), rows: rows)
    }

    private static let exifDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return f
    }()

    // MARK: Audio and video

    private static func media(_ url: URL, video: Bool) async -> DetailGroup? {
        let asset = AVURLAsset(url: url)
        var rows: [DetailRow] = []
        func add(_ label: String, _ value: String?) { if let value, !value.isEmpty { rows.append(DetailRow(label: label, value: value)) } }

        if let duration = try? await asset.load(.duration), duration.isNumeric, duration.seconds > 0 {
            add(String(localized: "Duration"), durationText(duration.seconds))
        }
        if let track = try? await asset.loadTracks(withMediaType: .video).first,
           let (size, fps, formats, rate) = try? await track.load(.naturalSize, .nominalFrameRate, .formatDescriptions, .estimatedDataRate) {
            add(String(localized: "Dimensions"), "\(Int(size.width)) × \(Int(size.height))")
            if fps > 0 { add(String(localized: "Frame rate"), "\(Double(fps).formatted(.number.precision(.fractionLength(0...2)))) fps") }
            add(String(localized: "Video codec"), formats.first.map { codec(CMFormatDescriptionGetMediaSubType($0)) })
            if rate > 0 { add(String(localized: "Video bit rate"), bitRate(Double(rate))) }
        }
        if let track = try? await asset.loadTracks(withMediaType: .audio).first,
           let (formats, rate) = try? await track.load(.formatDescriptions, .estimatedDataRate) {
            if let format = formats.first {
                add(String(localized: "Audio codec"), codec(CMFormatDescriptionGetMediaSubType(format)))
                if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee {
                    let khz = (asbd.mSampleRate / 1000).formatted(.number.precision(.fractionLength(0...1)))
                    let channels = asbd.mChannelsPerFrame == 1 ? String(localized: "mono")
                        : asbd.mChannelsPerFrame == 2 ? String(localized: "stereo")
                        : String(localized: "\(Int(asbd.mChannelsPerFrame)) channels")
                    add(String(localized: "Audio"), "\(khz) kHz, \(channels)")
                }
            }
            if rate > 0 { add(String(localized: "Audio bit rate"), bitRate(Double(rate))) }
        }
        if let metadata = try? await asset.load(.commonMetadata) {
            for (id, label) in [(AVMetadataIdentifier.commonIdentifierTitle, String(localized: "Title")),
                                (.commonIdentifierArtist, String(localized: "Artist")),
                                (.commonIdentifierAlbumName, String(localized: "Album"))] {
                if let item = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: id).first {
                    add(label, try? await item.load(.stringValue))
                }
            }
        }
        guard !rows.isEmpty else { return nil }
        return DetailGroup(title: video ? String(localized: "Video") : String(localized: "Audio"), rows: rows)
    }

    private static func durationText(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let h = total / 3600, m = total / 60 % 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    private static func bitRate(_ bitsPerSecond: Double) -> String {
        bitsPerSecond >= 1_000_000
            ? "\((bitsPerSecond / 1_000_000).formatted(.number.precision(.fractionLength(0...1)))) Mb/s"
            : "\(Int((bitsPerSecond / 1000).rounded())) kb/s"
    }

    /// A codec's four-character code with a friendly name for the common ones.
    private static func codec(_ code: FourCharCode) -> String {
        let names: [FourCharCode: String] = [
            kCMVideoCodecType_H264: "H.264", kCMVideoCodecType_HEVC: "HEVC (H.265)",
            kCMVideoCodecType_AppleProRes422: "ProRes 422", kCMVideoCodecType_AppleProRes4444: "ProRes 4444",
            kCMVideoCodecType_MPEG4Video: "MPEG-4", kCMVideoCodecType_AV1: "AV1", kCMVideoCodecType_VP9: "VP9",
            kAudioFormatMPEG4AAC: "AAC", kAudioFormatMPEGLayer3: "MP3", kAudioFormatAppleLossless: "Apple Lossless",
            kAudioFormatFLAC: "FLAC", kAudioFormatLinearPCM: "PCM", kAudioFormatOpus: "Opus", kAudioFormatAC3: "AC-3",
        ]
        if let name = names[code] { return name }
        let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }
        return String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespaces)
    }

    // MARK: PDF

    private static func pdf(_ url: URL) -> DetailGroup? {
        guard let doc = PDFDocument(url: url) else { return nil }
        var rows = [DetailRow(label: String(localized: "Pages"), value: "\(doc.pageCount)")]
        let attrs = doc.documentAttributes ?? [:]
        for (key, label) in [(PDFDocumentAttribute.titleAttribute, String(localized: "Title")),
                             (.authorAttribute, String(localized: "Author")),
                             (.creatorAttribute, String(localized: "Created with"))] {
            if let value = attrs[key] as? String, !value.isEmpty { rows.append(DetailRow(label: label, value: value)) }
        }
        rows.append(DetailRow(label: String(localized: "PDF version"), value: "\(doc.majorVersion).\(doc.minorVersion)"))
        if doc.isEncrypted { rows.append(DetailRow(label: String(localized: "Encrypted"), value: String(localized: "Yes"))) }
        return DetailGroup(title: "PDF", rows: rows)
    }

    // MARK: App

    private static func app(_ url: URL) -> DetailGroup? {
        guard let bundle = Bundle(url: url), let info = bundle.infoDictionary else { return nil }
        var rows: [DetailRow] = []
        if let v = info["CFBundleShortVersionString"] as? String {
            let build = info["CFBundleVersion"] as? String
            rows.append(DetailRow(label: String(localized: "Version"), value: build.map { $0 == v ? v : "\(v) (\($0))" } ?? v))
        }
        if let id = bundle.bundleIdentifier { rows.append(DetailRow(label: String(localized: "Identifier"), value: id)) }
        if let min = info["LSMinimumSystemVersion"] as? String {
            rows.append(DetailRow(label: String(localized: "Needs macOS"), value: min))
        }
        if let archs = bundle.executableArchitectures?.map(\.intValue) {
            let names = archs.compactMap { a -> String? in
                switch a {
                case NSBundleExecutableArchitectureARM64: return "Apple Silicon"
                case NSBundleExecutableArchitectureX86_64: return "Intel"
                default: return nil
                }
            }
            if !names.isEmpty { rows.append(DetailRow(label: String(localized: "Runs on"), value: names.joined(separator: ", "))) }
        }
        if let c = info["NSHumanReadableCopyright"] as? String, !c.isEmpty {
            rows.append(DetailRow(label: String(localized: "Copyright"), value: c))
        }
        return rows.isEmpty ? nil : DetailGroup(title: String(localized: "App"), rows: rows)
    }

    // MARK: Text

    private static func text(_ url: URL) -> DetailGroup? {
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= textLimit,
              let data = try? Data(contentsOf: url) else { return nil }
        var encoding = String.Encoding.utf8
        var string = String(data: data, encoding: .utf8)
        if string == nil {
            var converted: NSString?
            let raw = NSString.stringEncoding(for: data, encodingOptions: nil, convertedString: &converted, usedLossyConversion: nil)
            guard raw != 0, let converted else { return nil }
            encoding = String.Encoding(rawValue: raw)
            string = converted as String
        }
        guard let string else { return nil }
        var lines = 0, crlf = false
        var previous: UInt8 = 0
        for byte in data {
            if byte == 0x0A { lines += 1; if previous == 0x0D { crlf = true } }
            previous = byte
        }
        if let last = data.last, last != 0x0A { lines += 1 }
        let words = string.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
        return DetailGroup(title: String(localized: "Text"), rows: [
            DetailRow(label: String(localized: "Lines"), value: lines.formatted()),
            DetailRow(label: String(localized: "Words"), value: words.formatted()),
            DetailRow(label: String(localized: "Encoding"), value: String.localizedName(of: encoding)),
            DetailRow(label: String(localized: "Line endings"), value: crlf ? "CRLF (Windows)" : "LF (macOS, Linux)"),
        ])
    }
}
