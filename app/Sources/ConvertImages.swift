import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// BAM-42: what Convert Image… asks for. The pictures are read and written by the decoder
/// service; the app only names the files.
struct ConvertOptions: Sendable {
    enum Format: String, CaseIterable, Identifiable, Sendable {
        case jpeg, heic, png
        var id: String { rawValue }
        var title: String {
            switch self {
            case .jpeg: return "JPEG"
            case .heic: return "HEIC"
            case .png: return "PNG"
            }
        }
        var type: String {
            switch self {
            case .jpeg: return "public.jpeg"
            case .heic: return "public.heic"
            case .png: return "public.png"
            }
        }
        var fileExtension: String { self == .jpeg ? "jpg" : rawValue }
        var hasQuality: Bool { self != .png }
    }

    /// Longest side in pixels; 0 keeps the size.
    enum Size: Hashable, Sendable {
        case original, small, medium, large, custom
        var pixels: Int? {
            switch self {
            case .original, .custom: return nil
            case .small: return 640
            case .medium: return 1280
            case .large: return 2560
            }
        }
    }

    var format: Format
    var quality: Double
    /// Longest side in pixels, 0 for the original size.
    var maxPixels: Int
    var stripMetadata: Bool

    /// Pictures Convert Image… can take: what ImageIO reads, without RAW, PDF and vector files
    /// (the service checks the bytes again).
    static func accepts(_ url: URL) -> Bool {
        guard url.isFileURL, let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image) && !type.conforms(to: .pdf) && !type.conforms(to: .rawImage)
            && !type.conforms(to: .svg)
    }
}

@MainActor
enum ConvertDialog {
    final class Model: ObservableObject {
        @Published var format: ConvertOptions.Format
        @Published var quality: Double
        @Published var size: ConvertOptions.Size = .original
        @Published var custom = 1920
        @Published var strip: Bool
        init(format: ConvertOptions.Format, quality: Double, strip: Bool) {
            self.format = format
            self.quality = quality
            self.strip = strip
        }
    }

    static func run(count: Int) -> ConvertOptions? {
        let defaults = UserDefaults.standard
        let model = Model(format: ConvertOptions.Format(rawValue: defaults.string(forKey: "convertFormat") ?? "") ?? .jpeg,
                          quality: defaults.object(forKey: "convertQuality") as? Double ?? 0.85,
                          strip: defaults.bool(forKey: "convertStrip"))
        let alert = NSAlert()
        alert.messageText = count == 1
            ? String(localized: "Convert Image", comment: "Title of the Convert Image… dialog")
            : String(localized: "Convert \(count) Images", comment: "Title of the Convert Image… dialog; %lld is a number")
        alert.informativeText = String(localized: "The result is a new file beside the original. The original stays as it is.")
        alert.addButton(withTitle: String(localized: "Convert", comment: "Button in the Convert Image… dialog"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        let host = NSHostingView(rootView: ConvertOptionsView(model: model).bambooTinted())
        host.frame.size = NSSize(width: 320, height: 1)
        host.frame.size = NSSize(width: 320, height: ceil(host.fittingSize.height))
        alert.accessoryView = host
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        defaults.set(model.format.rawValue, forKey: "convertFormat")
        defaults.set(model.quality, forKey: "convertQuality")
        defaults.set(model.strip, forKey: "convertStrip")
        let pixels = model.size == .custom ? min(max(model.custom, 16), 16384) : (model.size.pixels ?? 0)
        return ConvertOptions(format: model.format, quality: model.quality, maxPixels: pixels, stripMetadata: model.strip)
    }
}

private struct ConvertOptionsView: View {
    @ObservedObject var model: ConvertDialog.Model

    var body: some View {
        Form {
            Picker("Format", selection: $model.format) {
                ForEach(ConvertOptions.Format.allCases) { Text($0.title).tag($0) }
            }
            if model.format.hasQuality {
                HStack {
                    Text("Quality")
                    Slider(value: $model.quality, in: 0.1...1)
                        .accessibilityLabel(String(localized: "Quality"))
                    Text("\(Int((model.quality * 100).rounded()))%").monospacedDigit().frame(width: 40, alignment: .trailing)
                }
            }
            Picker("Size", selection: $model.size) {
                Text("Original").tag(ConvertOptions.Size.original)
                Text("Small (640 px)").tag(ConvertOptions.Size.small)
                Text("Medium (1280 px)").tag(ConvertOptions.Size.medium)
                Text("Large (2560 px)").tag(ConvertOptions.Size.large)
                Text("Custom").tag(ConvertOptions.Size.custom)
            }
            if model.size == .custom {
                TextField("Longest side (px)", value: $model.custom, format: .number.grouping(.never))
            }
            Toggle("Remove metadata (EXIF, GPS)", isOn: $model.strip)
        }
        .font(.callout)
    }
}
