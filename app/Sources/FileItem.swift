import AppKit
import UniformTypeIdentifiers

/// One entry in a folder listing.
struct FileItem: Identifiable, Hashable {
    let url: URL
    /// The name on disk: what rename edits and what copies carry.
    let name: String
    /// The name to show. For a folder the localized one, as Finder and the sidebar show it
    /// (Plocha for Desktop); otherwise the same as `name`.
    let displayName: String
    let isDirectory: Bool
    let isPackage: Bool
    let isHidden: Bool
    let size: Int64?
    let modified: Date?
    let created: Date?
    let added: Date?
    let kind: String
    /// Finder tags, stored with the file itself.
    let tags: [String]
    /// When the file was last opened (Spotlight), filled only for Recents.
    var lastOpened: Date?
    /// A find of a search on a server: the folder it lies in, below the one searched.
    var foundIn: String?
    /// Unix permissions as `ls -l` prints them: "drwxr-xr-x".
    let permissions: String
    let owner: String
    let group: String

    var id: URL { url }

    /// A folder the app should browse into (packages such as .app open like files).
    var isBrowsable: Bool { isDirectory && !isPackage }

    static let resourceKeys: [URLResourceKey] = [
        .isDirectoryKey, .isPackageKey, .isHiddenKey, .fileSizeKey,
        .totalFileAllocatedSizeKey, .contentModificationDateKey, .localizedTypeDescriptionKey,
        .creationDateKey, .addedToDirectoryDateKey, .tagNamesKey,
    ]

    /// A folder by its address alone, nothing read from the disk: what a view shows until `init(url:)`,
    /// run off the main thread, has the rest.
    init(folder url: URL) {
        self.url = url
        self.name = url.lastPathComponent
        self.displayName = url.lastPathComponent
        self.isDirectory = true
        self.isPackage = false
        self.isHidden = url.lastPathComponent.hasPrefix(".")
        self.size = nil
        self.modified = nil
        self.created = nil
        self.added = nil
        self.kind = ""
        self.tags = []
        self.permissions = ""
        self.owner = ""
        self.group = ""
    }

    /// `known`: the address the list has for it already.
    init(url: URL, as known: URL? = nil) {
        let v = try? url.resourceValues(forKeys: Set(FileItem.resourceKeys))
        self.url = known ?? url
        self.name = url.lastPathComponent
        self.isDirectory = v?.isDirectory ?? false
        self.isPackage = v?.isPackage ?? false
        // Folders only: a file's localized name drops a hidden extension, and the list shows
        // names as they are on disk.
        self.displayName = (v?.isDirectory ?? false) && !(v?.isPackage ?? false)
            ? (try? url.resourceValues(forKeys: [.localizedNameKey]))?.localizedName ?? url.lastPathComponent
            : url.lastPathComponent
        self.isHidden = v?.isHidden ?? url.lastPathComponent.hasPrefix(".")
        self.size = (v?.isDirectory ?? false) ? nil : v?.fileSize.map(Int64.init)
        self.modified = v?.contentModificationDate
        self.created = v?.creationDate
        self.added = v?.addedToDirectoryDate
        self.kind = v?.localizedTypeDescription ?? ""
        self.tags = v?.tagNames ?? []
        var st = stat()
        if lstat(url.path, &st) == 0 {
            self.permissions = Permissions.string(st.st_mode)
            self.owner = Permissions.user(st.st_uid)
            self.group = Permissions.group(st.st_gid)
        } else {
            self.permissions = ""
            self.owner = ""
            self.group = ""
        }
    }

    /// An entry on an SFTP server, from its directory listing.
    init(remote url: URL, entry: RemoteEntry) {
        self.url = url
        self.name = entry.name
        self.displayName = entry.name
        let attrs = entry.attributes
        self.isDirectory = attrs.isDirectory
        self.isPackage = false
        self.isHidden = entry.name.hasPrefix(".")
        self.size = attrs.isDirectory ? nil : attrs.size.map { Int64($0) }
        self.modified = attrs.modified
        self.created = nil
        self.added = nil
        let type = UTType(filenameExtension: url.pathExtension)
        self.kind = attrs.isDirectory ? String(localized: "Folder", comment: "Kind of item") : (type?.localizedDescription ?? String(localized: "Document", comment: "Kind of item whose type is unknown"))
        self.tags = []
        self.permissions = attrs.permissions.map { Permissions.string(mode_t($0 & 0xffff)) } ?? ""
        // "drwxr-xr-x  2 david  david  4096 Dec 5 13:12 name": owner and group are fields 3 and 4.
        let fields = entry.longName.split(separator: " ", omittingEmptySubsequences: true)
        self.owner = fields.count > 3 ? String(fields[2]) : attrs.uid.map(String.init) ?? ""
        self.group = fields.count > 3 ? String(fields[3]) : attrs.gid.map(String.init) ?? ""
    }

    /// BAM-147: the icon of the item's type, in the folder colour; no question to the file, so it
    /// is safe while a view is drawn. `FileIcons.real` gives the file's own icon afterwards.
    @MainActor var quickIcon: NSImage { themedIcon(FileIcons.quick(name: name, isDirectory: isDirectory, isPackage: isPackage)) }

    /// What a list shows at once: the real icon from memory, else the type's. No disk question.
    @MainActor var shownIcon: NSImage {
        if url.isFileURL, let hit = FileIcons.cached(path: url.path, modified: modified) { return themedIcon(hit) }
        return quickIcon
    }

    /// Folders get Bamboo's highlight colour; apps, packages and files are as they are.
    @MainActor func themedIcon(_ image: NSImage) -> NSImage { isBrowsable ? FolderIcon.themed(image) : image }

    /// Folders in Bamboo's highlight colour (FolderIcon), apps and other packages as they are.
    @MainActor var icon: NSImage {
        if url.isFileURL { return FolderIcon.icon(forFile: url.path, isFolder: isBrowsable) }
        if isDirectory { return FolderIcon.themed(NSWorkspace.shared.icon(for: .folder)) }
        return NSWorkspace.shared.icon(for: UTType(filenameExtension: url.pathExtension) ?? .data)
    }
}

enum ViewMode: String, CaseIterable, Identifiable, Codable {
    case details, icons
    var id: String { rawValue }
    var title: String { self == .details ? String(localized: "Details", comment: "View mode: a list with columns") : String(localized: "Icons", comment: "View mode: a grid of icons") }
    var symbol: String { self == .details ? "list.bullet" : "square.grid.2x2" }
}

enum SortKey: String, Codable, CaseIterable, Identifiable {
    case name, modified, created, added, size, kind, permissions, owner, group, lastOpened
    var id: String { rawValue }
    var title: String {
        switch self {
        case .name: return String(localized: "Name")
        case .modified: return String(localized: "Date Modified")
        case .created: return String(localized: "Date Created")
        case .added: return String(localized: "Date Added")
        case .size: return String(localized: "Size")
        case .kind: return String(localized: "Kind")
        case .permissions: return String(localized: "Permissions")
        case .owner: return String(localized: "Owner")
        case .group: return String(localized: "Group")
        case .lastOpened: return String(localized: "Date Last Opened")
        }
    }
    /// Keys a normal folder offers; Date Last Opened only makes sense in Recents.
    static let folderKeys: [SortKey] = [.name, .modified, .created, .added, .size, .kind, .permissions, .owner, .group]
}

struct SortOrder: Equatable, Codable {
    var key: SortKey = .name
    var ascending = true
    /// Folders before files whatever the key, as Finder's "Keep Folders on Top". On by default.
    var foldersFirst = true

    init(key: SortKey = .name, ascending: Bool = true, foldersFirst: Bool = true) {
        self.key = key
        self.ascending = ascending
        self.foldersFirst = foldersFirst
    }

    /// A saved order from before foldersFirst existed keeps its key and direction.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decodeIfPresent(SortKey.self, forKey: .key) ?? .name
        ascending = try c.decodeIfPresent(Bool.self, forKey: .ascending) ?? true
        foldersFirst = try c.decodeIfPresent(Bool.self, forKey: .foldersFirst) ?? true
    }

    func sort(_ items: [FileItem]) -> [FileItem] {
        items.sorted { a, b in
            if foldersFirst, a.isBrowsable != b.isBrowsable { return a.isBrowsable }
            let result: ComparisonResult
            switch key {
            case .name: result = a.displayName.localizedStandardCompare(b.displayName)
            case .modified: result = compare(a.modified ?? .distantPast, b.modified ?? .distantPast)
            case .created: result = compare(a.created ?? .distantPast, b.created ?? .distantPast)
            case .added: result = compare(a.added ?? .distantPast, b.added ?? .distantPast)
            case .lastOpened: result = compare(a.lastOpened ?? .distantPast, b.lastOpened ?? .distantPast)
            case .size: result = compare(a.size ?? -1, b.size ?? -1)
            case .kind: result = a.kind.localizedStandardCompare(b.kind)
            case .permissions: result = a.permissions.compare(b.permissions)
            case .owner: result = a.owner.localizedStandardCompare(b.owner)
            case .group: result = a.group.localizedStandardCompare(b.group)
            }
            if result == .orderedSame { return a.displayName.localizedStandardCompare(b.displayName) == .orderedAscending }
            return ascending ? result == .orderedAscending : result == .orderedDescending
        }
    }

    private func compare<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult {
        a < b ? .orderedAscending : (a > b ? .orderedDescending : .orderedSame)
    }
}

enum Format {
    /// Only the views use it, on the main thread.
    @MainActor static let size: ByteCountFormatter = {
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

    /// Day and month always with two digits and a 24-hour time, in the order of the system's
    /// region ("06. 11. 2026 10:55"): with digits of equal width the column lines up.
    static let fixedDate: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("ddMMyyyyHHmm")
        return f
    }()

    /// A date in the details list, as Settings asks for.
    @MainActor
    static func listDate(_ date: Date?) -> String {
        guard let date else { return "" }
        return (Settings.shared.relativeDates ? Format.date : fixedDate).string(from: date)
    }
}

extension URL {
    /// Path with the home folder shortened to ~, for display.
    var displayPath: String {
        if isRemote { return absoluteString.removingPercentEncoding ?? absoluteString }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path == home || path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    /// Name shown in tabs and the sidebar ("/" becomes the disk name, a server root its name).
    var displayName: String {
        if isMTP, path == "/" || path.isEmpty { return MTPPhones.name(host ?? "") }
        if isRemote { return path == "/" || path.isEmpty ? (host ?? String(localized: "Server")) : lastPathComponent }
        return FileManager.default.displayName(atPath: path)
    }

    var isSFTP: Bool { scheme?.lowercased() == "sftp" }
    var isS3: Bool { scheme?.lowercased() == "s3" }
    var isFTP: Bool { scheme?.lowercased() == "ftp" }
    /// An Android phone Bamboo browses itself over MTP (see MTP.swift).
    var isMTP: Bool { scheme?.lowercased() == "mtp" }
    /// A server or phone Bamboo browses itself (SFTP, FTP, S3, MTP), as opposed to a mounted disk.
    var isRemote: Bool { isSFTP || isS3 || isFTP || isMTP }

    /// The same place written one way: file paths standardized, no trailing "/" on server paths.
    var normalized: URL {
        if isFileURL { return standardizedFileURL }
        guard isRemote, let target = RemoteTarget(self) else { return self }
        var p = path
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return target.url(path: p)
    }

    var volumeURL: URL? { try? resourceValues(forKeys: [.volumeURLKey]).volume }

    /// The path written one way ("." and ".." taken out, /tmp for /private/tmp), worked out from the text alone.
    /// `standardizedFileURL` gives the same for an existing path, but it asks the disk, and so do
    /// `URL(fileURLWithPath:)` and `appendingPathComponent` without `isDirectory`. A share that has stopped
    /// answering holds such a call for as long as it stays silent, so nothing a view runs while it is drawn
    /// may use them on a path that can be on a share (#101).
    var plainPath: String {
        guard isFileURL else { return path }
        var p = standardized.path
        for root in ["/private/tmp", "/private/var", "/private/etc"] where p == root || p.hasPrefix(root + "/") {
            p.removeFirst("/private".count)
        }
        return p
    }

    /// The folder at `plainPath`, without asking the disk whether it is one.
    var plainFolder: URL { URL(fileURLWithPath: plainPath, isDirectory: true) }
}

/// Unix permissions and owners, the way `ls -l` shows them.
enum Permissions {
    static func string(_ mode: mode_t) -> String {
        let type: Character
        switch mode & S_IFMT {
        case S_IFDIR: type = "d"
        case S_IFLNK: type = "l"
        default: type = "-"
        }
        var out = String(type)
        let bits: [(mode_t, Character)] = [
            (S_IRUSR, "r"), (S_IWUSR, "w"), (S_IXUSR, "x"),
            (S_IRGRP, "r"), (S_IWGRP, "w"), (S_IXGRP, "x"),
            (S_IROTH, "r"), (S_IWOTH, "w"), (S_IXOTH, "x"),
        ]
        for (bit, char) in bits { out.append(mode & bit != 0 ? char : "-") }
        // setuid, setgid and sticky take the execute place, as ls shows them: lower case when
        // execute is on as well.
        var chars = Array(out)
        for (bit, place, letter) in [(S_ISUID, 3, "s"), (S_ISGID, 6, "s"), (S_ISVTX, 9, "t")] as [(mode_t, Int, Character)]
            where mode & bit != 0 {
            chars[place] = chars[place] == "x" ? letter : Character(letter.uppercased())
        }
        return String(chars)
    }

    // Names looked up once per id; a folder has thousands of files but a handful of owners.
    nonisolated(unsafe) private static var users: [uid_t: String] = [:]
    nonisolated(unsafe) private static var groups: [gid_t: String] = [:]
    private static let lock = NSLock()

    static func user(_ id: uid_t) -> String {
        lock.lock(); defer { lock.unlock() }
        if let hit = users[id] { return hit }
        let name = getpwuid(id).map { String(cString: $0.pointee.pw_name) } ?? String(id)
        users[id] = name
        return name
    }

    static func group(_ id: gid_t) -> String {
        lock.lock(); defer { lock.unlock() }
        if let hit = groups[id] { return hit }
        let name = getgrgid(id).map { String(cString: $0.pointee.gr_name) } ?? String(id)
        groups[id] = name
        return name
    }
}
