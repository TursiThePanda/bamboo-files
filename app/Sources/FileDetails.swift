import AudioToolbox
import CoreMedia
import Foundation
import ImageIO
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

    /// `load` on a background thread; cancelling the caller (another file selected) cancels it.
    static func loadOffMain(_ url: URL, isPackage: Bool = false) async -> DetailGroup? {
        let task = Task.detached(priority: .utility) { await load(url, isPackage: isPackage) }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    /// Reading the file itself: on a Dispatch thread and through its volume's line, so a share that does
    /// not answer holds neither the cooperative pool nor one more thread per file selected (#101).
    private static func onVolume<T: Sendable>(_ url: URL, _ work: @escaping @Sendable () -> T?) async -> T? {
        (try? await VolumeGate.shared.run(on: url, qos: .utility, work)) ?? nil
    }

    static func load(_ url: URL, isPackage: Bool) async -> DetailGroup? {
        guard url.isFileURL else { return nil }
        let type = await onVolume(url) { (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType }
        if Task.isCancelled { return nil }
        if isPackage, type?.conforms(to: .application) == true { return await onVolume(url) { app(url) } }
        guard let type else { return nil }
        if type.conforms(to: .image) { return await onVolume(url) { image(url) } }
        if type.conforms(to: .audiovisualContent) { return await onVolume(url) { media(url, type: type, video: !type.conforms(to: .audio)) } }
        if type.conforms(to: .pdf) { return await onVolume(url) { pdf(url) } }
        if type.conforms(to: .text) { return await onVolume(url) { text(url) } }
        return nil
    }

    // MARK: Image

    private static func image(_ url: URL) -> DetailGroup? {
        guard let p = DecoderClient.imageInfo(url) else { return nil }
        var rows: [DetailRow] = []
        func add(_ label: String, _ value: String?) { if let value, !value.isEmpty { rows.append(DetailRow(label: label, value: value)) } }

        if let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int {
            // Orientations 5 to 8 turn the picture by a quarter, so it is shown h wide and w high.
            let turned = (5...8).contains((p[kCGImagePropertyOrientation] as? Int) ?? 1)
            add(String(localized: "Dimensions"), turned ? "\(h) × \(w)" : "\(w) × \(h)")
        }
        if let dpi = (p[kCGImagePropertyDPIWidth] as? Double).flatMap(SafeNumber.whole) { add(String(localized: "Resolution"), "\(dpi) dpi") }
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
        if let t = exif[kCGImagePropertyExifExposureTime] as? Double, t > 0, let part = SafeNumber.whole(1 / t) {
            add(String(localized: "Exposure"), t < 1 ? "1/\(part) s" : "\(t.formatted()) s")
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
            if let alt = (gps[kCGImagePropertyGPSAltitude] as? Double).flatMap(SafeNumber.whole) {
                add(String(localized: "Altitude"), "\(alt) m")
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

    private static func media(_ url: URL, type: UTType, video: Bool) -> DetailGroup? {
        // The service parses the file; this only formats what it reports.
        guard let info = DecoderClient.mediaInfo(url, typeHint: type.identifier) else { return nil }
        var rows: [DetailRow] = []
        func add(_ label: String, _ value: String?) { if let value, !value.isEmpty { rows.append(DetailRow(label: label, value: value)) } }

        if let seconds = info["duration"] as? Double, seconds > 0 { add(String(localized: "Duration"), durationText(seconds)) }
        if let v = info["video"] as? [String: Any] {
            if let w = v["width"] as? Int, let h = v["height"] as? Int { add(String(localized: "Dimensions"), "\(w) × \(h)") }
            if let fps = v["fps"] as? Double, fps > 0 {
                add(String(localized: "Frame rate"), "\(fps.formatted(.number.precision(.fractionLength(0...2)))) fps")
            }
            add(String(localized: "Video codec"), SafeNumber.fourCharCode(v["codec"] as? Int).map(codec))
            if let rate = v["rate"] as? Double, rate > 0 { add(String(localized: "Video bit rate"), bitRate(rate)) }
        }
        if let a = info["audio"] as? [String: Any] {
            add(String(localized: "Audio codec"), SafeNumber.fourCharCode(a["codec"] as? Int).map(codec))
            if let sampleRate = a["sampleRate"] as? Double, let channelCount = a["channels"] as? Int {
                let khz = (sampleRate / 1000).formatted(.number.precision(.fractionLength(0...1)))
                let channels = channelCount == 1 ? String(localized: "mono")
                    : channelCount == 2 ? String(localized: "stereo")
                    : String(localized: "\(channelCount) channels")
                add(String(localized: "Audio"), "\(khz) kHz, \(channels)")
            }
            if let rate = a["rate"] as? Double, rate > 0 { add(String(localized: "Audio bit rate"), bitRate(rate)) }
        }
        add(String(localized: "Title"), info["title"] as? String)
        add(String(localized: "Artist"), info["artist"] as? String)
        add(String(localized: "Album"), info["album"] as? String)
        guard !rows.isEmpty else { return nil }
        return DetailGroup(title: video ? String(localized: "Video") : String(localized: "Audio"), rows: rows)
    }

    private static func durationText(_ seconds: Double) -> String? {
        guard let total = SafeNumber.whole(seconds) else { return nil }
        let h = total / 3600, m = total / 60 % 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    private static func bitRate(_ bitsPerSecond: Double) -> String? {
        guard bitsPerSecond.isFinite else { return nil }
        return bitsPerSecond >= 1_000_000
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
        guard let info = DecoderClient.pdfInfo(url), let pages = info["pages"] as? Int else { return nil }
        var rows = [DetailRow(label: String(localized: "Pages"), value: "\(pages)")]
        for (key, label) in [("title", String(localized: "Title")), ("author", String(localized: "Author")),
                             ("creator", String(localized: "Created with"))] {
            if let value = info[key] as? String, !value.isEmpty { rows.append(DetailRow(label: label, value: value)) }
        }
        if let major = info["major"] as? Int, let minor = info["minor"] as? Int {
            rows.append(DetailRow(label: String(localized: "PDF version"), value: "\(major).\(minor)"))
        }
        if info["encrypted"] as? Bool == true { rows.append(DetailRow(label: String(localized: "Encrypted"), value: String(localized: "Yes"))) }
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
        // Counted on the decoded text, not the bytes: in UTF-16 a 0x0A byte is not a line break.
        // CR alone ended lines on classic Mac OS and still comes up in old files.
        var lines = 0, lf = 0, crlf = 0, cr = 0
        var afterCR = false, open = false
        for scalar in string.unicodeScalars {
            switch scalar {
            case "\n":
                if afterCR { crlf += 1; cr -= 1 } else { lf += 1; lines += 1 }
                afterCR = false; open = false
            case "\r":
                cr += 1; lines += 1; afterCR = true; open = false
            default:
                afterCR = false; open = true
            }
        }
        if open { lines += 1 }
        let kinds = [lf, crlf, cr].filter { $0 > 0 }.count
        let endings = kinds > 1 ? String(localized: "Mixed")
            : crlf > 0 ? "CRLF (Windows)"
            : cr > 0 ? String(localized: "CR (classic Mac OS)", comment: "Line endings of a text file: carriage return only, as Mac OS 9 and older wrote them")
            : "LF (macOS, Linux)"
        let words = string.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
        return DetailGroup(title: String(localized: "Text"), rows: [
            DetailRow(label: String(localized: "Lines"), value: lines.formatted()),
            DetailRow(label: String(localized: "Words"), value: words.formatted()),
            DetailRow(label: String(localized: "Encoding"), value: String.localizedName(of: encoding)),
            DetailRow(label: String(localized: "Line endings"), value: endings),
        ])
    }
}
