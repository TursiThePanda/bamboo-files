import Foundation
import UniformTypeIdentifiers

/// What a double-click on a picture opens. Settings > General > Picture viewer decides for all
/// pictures, except for the types given an app in Get Info: there the default app macOS has for the
/// type wins, or the choice made in Get Info would do nothing.
enum PictureOpener: Equatable {
    case viewer
    case systemDefault
    case app(String)

    /// `choice` is Settings.imageApp, `ownApp` the types (identifiers) given an app in Get Info.
    static func of(_ type: UTType?, choice: String, ownApp: Set<String>) -> PictureOpener {
        if let type, ownApp.contains(type.identifier) { return .systemDefault }
        switch choice {
        case "bamboo": return .viewer
        case "system": return .systemDefault
        default: return .app(choice)
        }
    }

    /// The type of a picture by its extension; nil for everything else.
    static func pictureType(_ url: URL) -> UTType? {
        guard let type = UTType(filenameExtension: url.pathExtension),
              type.conforms(to: .image), !type.conforms(to: .pdf) else { return nil }
        return type
    }
}
