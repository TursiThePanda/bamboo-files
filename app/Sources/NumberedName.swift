import Foundation
import UniformTypeIdentifiers

/// The next free name: "photo.jpg" gives "photo 2.jpg". The end of a folder's name after a dot is not an
/// extension: "release 1.5" gives "release 1.5 2" (#58). An app or another package keeps its extension.
enum NumberedName {
    static func split(_ name: String, isFolder: Bool) -> (base: String, ext: String) {
        let ext = (name as NSString).pathExtension
        guard !ext.isEmpty else { return (name, "") }
        if isFolder, UTType(filenameExtension: ext, conformingTo: .package).map(\.isDeclared) != true { return (name, "") }
        return ((name as NSString).deletingPathExtension, ext)
    }

    static func with(_ name: String, isFolder: Bool, insert: String) -> String {
        let (base, ext) = split(name, isFolder: isFolder)
        return base + insert + (ext.isEmpty ? "" : "." + ext)
    }
}
