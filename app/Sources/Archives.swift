import Foundation

/// Archive formats Bamboo writes. Reading uses the system's bsdtar (libarchive), which also opens
/// 7z, RAR, xar, cpio and ISO; ZIP goes through ditto both ways so macOS metadata survives.
enum ArchiveFormat: String, CaseIterable, Identifiable {
    // 7z is read but not written: the macOS bsdtar cannot write it ("--format 7zip is not supported").
    case zip, tarGz, tarXz, tarBz2, tar
    var id: String { rawValue }

    var title: String {
        switch self {
        case .zip: return "ZIP"
        case .tarGz: return "tar.gz"
        case .tarXz: return "tar.xz"
        case .tarBz2: return "tar.bz2"
        case .tar: return "tar"
        }
    }

    var fileExtension: String {
        switch self {
        case .zip: return "zip"
        case .tarGz: return "tar.gz"
        case .tarXz: return "tar.xz"
        case .tarBz2: return "tar.bz2"
        case .tar: return "tar"
        }
    }

    /// bsdtar options for writing this format (not used for ZIP).
    var tarOptions: [String] {
        switch self {
        case .zip: return []
        case .tarGz: return ["-z"]
        case .tarXz: return ["-J"]
        case .tarBz2: return ["-j"]
        case .tar: return []
        }
    }

    /// Extensions Bamboo can extract (the last one, or the last two for .tar.gz and the like).
    static let readable: Set<String> = [
        "zip", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz", "7z", "rar", "xar", "cpio",
        "lzma", "jar",
    ]

    static func isArchive(_ url: URL) -> Bool { url.isFileURL && readable.contains(url.pathExtension.lowercased()) }

    /// "photos.tar.gz" -> "photos"
    static func baseName(_ url: URL) -> String {
        var name = url.deletingPathExtension().lastPathComponent
        if (name as NSString).pathExtension.lowercased() == "tar" { name = (name as NSString).deletingPathExtension }
        return name
    }
}
