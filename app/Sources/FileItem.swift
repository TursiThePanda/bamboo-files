import AppKit
import UniformTypeIdentifiers

/// One entry in a folder listing.
struct FileItem: Identifiable, Hashable {
    let url: URL
    let name: String
    let isDirectory: Bool
    let isPackage: Bool
    let isHidden: Bool
    let size: Int64?
    let modified: Date?
    let kind: String

    var id: URL { url }

    /// A folder the app should browse into (packages such as .app open like files).
    var isBrowsable: Bool { isDirectory && !isPackage }

    static let resourceKeys: [URLResourceKey] = [
        .isDirectoryKey, .isPackageKey, .isHiddenKey, .fileSizeKey,
        .totalFileAllocatedSizeKey, .contentModificationDateKey, .localizedTypeDescriptionKey,
    ]

    init(url: URL) {
        let v = try? url.resourceValues(forKeys: Set(FileItem.resourceKeys))
        self.url = url
        self.name = url.lastPathComponent
        self.isDirectory = v?.isDirectory ?? false
        self.isPackage = v?.isPackage ?? false
        self.isHidden = v?.isHidden ?? url.lastPathComponent.hasPrefix(".")
        self.size = (v?.isDirectory ?? false) ? nil : v?.fileSize.map(Int64.init)
        self.modified = v?.contentModificationDate
        self.kind = v?.localizedTypeDescription ?? ""
    }

    var icon: NSImage { NSWorkspace.shared.icon(forFile: url.path) }
}

enum ViewMode: String, CaseIterable, Identifiable, Codable {
    case details, icons
    var id: String { rawValue }
    var title: String { self == .details ? "Details" : "Icons" }
    var symbol: String { self == .details ? "list.bullet" : "square.grid.2x2" }
}

enum SortKey: String, Codable {
    case name, modified, size, kind
}

struct SortOrder: Equatable, Codable {
    var key: SortKey = .name
    var ascending = true

    /// Folders always come first, the way Windows Explorer sorts.
    func sort(_ items: [FileItem]) -> [FileItem] {
        items.sorted { a, b in
            if a.isBrowsable != b.isBrowsable { return a.isBrowsable }
            let result: ComparisonResult
            switch key {
            case .name: result = a.name.localizedStandardCompare(b.name)
            case .modified: result = compare(a.modified ?? .distantPast, b.modified ?? .distantPast)
            case .size: result = compare(a.size ?? -1, b.size ?? -1)
            case .kind: result = a.kind.localizedStandardCompare(b.kind)
            }
            if result == .orderedSame { return a.name.localizedStandardCompare(b.name) == .orderedAscending }
            return ascending ? result == .orderedAscending : result == .orderedDescending
        }
    }

    private func compare<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult {
        a < b ? .orderedAscending : (a > b ? .orderedDescending : .orderedSame)
    }
}

enum Format {
    static let size: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    static let date: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return f
    }()
}

extension URL {
    /// Path with the home folder shortened to ~, for display.
    var displayPath: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }

    /// Name shown in tabs and the sidebar ("/" becomes the disk name).
    var displayName: String {
        FileManager.default.displayName(atPath: path)
    }

    var volumeURL: URL? { try? resourceValues(forKeys: [.volumeURLKey]).volume }
}
