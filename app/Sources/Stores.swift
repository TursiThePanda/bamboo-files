import AppKit
import Combine

/// App-wide preferences, kept in UserDefaults.
@MainActor
final class Settings: ObservableObject {
    static let shared = Settings()
    private let defaults = UserDefaults.standard

    @Published var showHidden: Bool { didSet { defaults.set(showHidden, forKey: "showHidden") } }
    @Published var defaultViewMode: ViewMode {
        didSet { defaults.set(defaultViewMode.rawValue, forKey: "defaultViewMode") }
    }
    @Published var sortOrder: SortOrder {
        didSet { if let data = try? JSONEncoder().encode(sortOrder) { defaults.set(data, forKey: "sortOrder") } }
    }
    /// Details view columns that are switched on, shared by every pane and window.
    @Published var columns: Set<String> { didSet { defaults.set(Array(columns), forKey: "columns") } }
    /// The same for the right pane of two panes; it starts as a copy of the left pane's choice.
    @Published var columnsRight: Set<String> { didSet { defaults.set(Array(columnsRight), forKey: "columnsRight") } }

    /// Columns of a pane: 0 is the left (or only) pane, 1 the right one.
    func columns(pane: Int) -> Set<String> { pane == 1 ? columnsRight : columns }
    private var folderViews: [String: String]
    /// Icon size in the details list (points); pinch or ⌘+ / ⌘- changes it.
    @Published var listIconSize: CGFloat { didSet { defaults.set(Double(listIconSize), forKey: "listIconSize") } }
    /// Icon size in the icons grid.
    @Published var gridIconSize: CGFloat { didSet { defaults.set(Double(gridIconSize), forKey: "gridIconSize") } }
    /// Dates in the details list as "Today at 15:25" (on) or always as digits that line up (off).
    @Published var relativeDates: Bool { didSet { defaults.set(relativeDates, forKey: "relativeDates") } }
    /// Highlight colour: an AppColor raw value ("folder" follows the macOS folder colour).
    @Published var appColor: String { didSet { defaults.set(appColor, forKey: "appColor") } }
    /// Format of File > Compress: an ArchiveFormat raw value.
    @Published var archiveFormat: String { didSet { defaults.set(archiveFormat, forKey: "archiveFormat") } }
    /// Move an archive to the Trash once it has been extracted.
    @Published var trashArchiveAfterExtract: Bool { didSet { defaults.set(trashArchiveAfterExtract, forKey: "trashArchiveAfterExtract") } }
    /// Double-click on an archive extracts it in Bamboo instead of opening it in its app.
    @Published var extractOnOpen: Bool { didSet { defaults.set(extractOnOpen, forKey: "extractOnOpen") } }
    /// 7z archives with a password also hide the names of the files inside (7-Zip -mhe).
    @Published var encryptArchiveNames: Bool { didSet { defaults.set(encryptArchiveNames, forKey: "encryptArchiveNames") } }
    /// Archive passwords are saved in the Keychain and tried first when extracting.
    @Published var rememberArchivePasswords: Bool { didSet { defaults.set(rememberArchivePasswords, forKey: "rememberArchivePasswords") } }
    /// Last part size chosen in Compress… (MB).
    @Published var archiveSplitMB: Double { didSet { defaults.set(archiveSplitMB, forKey: "archiveSplitMB") } }
    /// Part size of S3 multipart uploads (MB); files larger than one part are sent in parts.
    /// Server files opened in an app go back to the server whenever they are saved.
    @Published var uploadEditedFiles: Bool { didSet { defaults.set(uploadEditedFiles, forKey: "uploadEditedFiles") } }
    /// Bundle id of the app Open in Terminal uses; the Mac's own Terminal by default.
    @Published var terminalApp: String { didSet { defaults.set(terminalApp, forKey: "terminalApp") } }
    @Published var s3PartMB: Int { didSet { defaults.set(s3PartMB, forKey: "s3PartMB") } }
    /// Storage class of files uploaded to S3 ("STANDARD", "STANDARD_IA", ...).
    @Published var s3StorageClass: String { didSet { defaults.set(s3StorageClass, forKey: "s3StorageClass") } }
    /// The S3 client runs off the main thread and reads these straight from UserDefaults.
    nonisolated static var sharedS3PartMB: Int { (UserDefaults.standard.object(forKey: "s3PartMB") as? Int) ?? 64 }
    nonisolated static var sharedS3StorageClass: String { UserDefaults.standard.string(forKey: "s3StorageClass") ?? "STANDARD" }
    /// Sidebar sections switched off in Settings.
    @Published var hiddenSections: Set<String> { didSet { defaults.set(Array(hiddenSections), forKey: "hiddenSections") } }
    /// Buttons in the one-pane header, in order; the rest are in its ≡ menu.
    @Published var headerButtons: [HeaderButton] { didSet { defaults.set(headerButtons.map(\.rawValue), forKey: "headerButtons") } }

    func shows(_ section: SidebarSection) -> Bool { !hiddenSections.contains(section.rawValue) }

    static let listIconRange: ClosedRange<CGFloat> = 16...64
    static let gridIconRange: ClosedRange<CGFloat> = 32...256

    /// Scales the icon size of a view by `factor`, inside its range.
    func zoomIcons(_ mode: ViewMode, by factor: CGFloat) {
        switch mode {
        case .details: listIconSize = (listIconSize * factor).clamped(to: Self.listIconRange)
        case .icons: gridIconSize = (gridIconSize * factor).clamped(to: Self.gridIconRange)
        }
    }

    /// One step of ⌘+ / ⌘-: the next size in a fixed ladder.
    func stepIcons(_ mode: ViewMode, bigger: Bool) {
        let ladder: [CGFloat] = mode == .details ? [16, 20, 24, 32, 40, 48, 64] : [32, 48, 64, 96, 128, 176, 256]
        let current = mode == .details ? listIconSize : gridIconSize
        let next = bigger ? ladder.first { $0 > current + 0.5 } ?? ladder.last! : ladder.last { $0 < current - 0.5 } ?? ladder.first!
        if mode == .details { listIconSize = next } else { gridIconSize = next }
    }

    /// Optional columns, in table order. Name is always shown; Date Last Opened only in Recents.
    static let optionalColumns: [SortKey] = [.modified, .created, .added, .size, .kind, .permissions, .owner, .group]

    private init() {
        showHidden = defaults.bool(forKey: "showHidden")
        defaultViewMode = ViewMode(rawValue: defaults.string(forKey: "defaultViewMode") ?? "") ?? .details
        folderViews = defaults.dictionary(forKey: "folderViews") as? [String: String] ?? [:]
        listIconSize = CGFloat(defaults.object(forKey: "listIconSize") as? Double ?? 16).clamped(to: Self.listIconRange)
        gridIconSize = CGFloat(defaults.object(forKey: "gridIconSize") as? Double ?? 64).clamped(to: Self.gridIconRange)
        relativeDates = defaults.bool(forKey: "relativeDates")
        archiveFormat = defaults.string(forKey: "archiveFormat") ?? "zip"
        trashArchiveAfterExtract = defaults.bool(forKey: "trashArchiveAfterExtract")
        extractOnOpen = defaults.bool(forKey: "extractOnOpen")
        encryptArchiveNames = defaults.object(forKey: "encryptArchiveNames") as? Bool ?? true
        rememberArchivePasswords = defaults.bool(forKey: "rememberArchivePasswords")
        archiveSplitMB = defaults.object(forKey: "archiveSplitMB") as? Double ?? 100
        s3PartMB = defaults.object(forKey: "s3PartMB") as? Int ?? 64
        uploadEditedFiles = defaults.object(forKey: "uploadEditedFiles") as? Bool ?? true
        terminalApp = defaults.string(forKey: "terminalApp") ?? Terminals.appleTerminal
        s3StorageClass = defaults.string(forKey: "s3StorageClass") ?? "STANDARD"
        appColor = defaults.string(forKey: "appColor") ?? "folder"
        hiddenSections = Set(defaults.stringArray(forKey: "hiddenSections") ?? [])
        headerButtons = defaults.stringArray(forKey: "headerButtons")?.compactMap(HeaderButton.init(rawValue:)) ?? HeaderButton.standard
        let left = defaults.stringArray(forKey: "columns") ?? ["modified", "size", "kind"]
        columns = Set(left)
        columnsRight = Set(defaults.stringArray(forKey: "columnsRight") ?? left)
        // Saved at once, so later changes to the left pane do not carry over to the right one.
        if defaults.stringArray(forKey: "columnsRight") == nil { defaults.set(left, forKey: "columnsRight") }
        sortOrder = defaults.data(forKey: "sortOrder").flatMap { try? JSONDecoder().decode(SortOrder.self, from: $0) } ?? SortOrder()
    }

    func toggleColumn(_ key: SortKey, pane: Int = 0) {
        if pane == 1 {
            if columnsRight.contains(key.rawValue) { columnsRight.remove(key.rawValue) } else { columnsRight.insert(key.rawValue) }
        } else {
            if columns.contains(key.rawValue) { columns.remove(key.rawValue) } else { columns.insert(key.rawValue) }
        }
    }

    func viewMode(for url: URL) -> ViewMode {
        folderViews[url.absoluteString].flatMap(ViewMode.init(rawValue:)) ?? defaultViewMode
    }

    func setViewMode(_ mode: ViewMode, for url: URL) {
        folderViews[url.absoluteString] = mode.rawValue
        defaults.set(folderViews, forKey: "folderViews")
    }
}

struct Favorite: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var path: String
    var url: URL { URL(fileURLWithPath: path) }
}

/// Sidebar favourites. Starts with the usual home folders; the user can change everything.
@MainActor
final class FavoritesStore: ObservableObject {
    static let shared = FavoritesStore()
    private let key = "favorites"

    @Published var items: [Favorite] { didSet { save() } }

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode([Favorite].self, from: data) {
            items = saved
        } else {
            items = FavoritesStore.defaults()
        }
    }

    static func defaults() -> [Favorite] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var list = [Favorite(name: home.lastPathComponent, path: home.path)]
        let dirs: [FileManager.SearchPathDirectory] = [
            .desktopDirectory, .documentDirectory, .downloadsDirectory,
            .picturesDirectory, .musicDirectory, .moviesDirectory,
        ]
        for dir in dirs {
            if let url = fm.urls(for: dir, in: .userDomainMask).first {
                list.append(Favorite(name: url.displayName, path: url.path))
            }
        }
        // The system's own name for the folder, in the language of the Mac.
        list.append(Favorite(name: fm.displayName(atPath: "/Applications"), path: "/Applications"))
        return list
    }

    func contains(_ url: URL) -> Bool { items.contains { $0.path == url.standardizedFileURL.path } }

    func add(_ url: URL) {
        let path = url.standardizedFileURL.path
        guard !items.contains(where: { $0.path == path }) else { return }
        items.append(Favorite(name: url.lastPathComponent.isEmpty ? path : url.lastPathComponent, path: path))
    }

    func remove(_ id: Favorite.ID) { items.removeAll { $0.id == id } }

    func rename(_ id: Favorite.ID, to name: String) {
        guard let i = items.firstIndex(where: { $0.id == id }), !name.isEmpty else { return }
        items[i].name = name
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) { UserDefaults.standard.set(data, forKey: key) }
    }
}

/// Mounted volumes, split into local disks and network shares. Follows mounts and unmounts.
@MainActor
final class VolumesStore: ObservableObject {
    static let shared = VolumesStore()

    struct Volume: Identifiable, Hashable {
        let url: URL
        let name: String
        let isLocal: Bool
        let isEjectable: Bool
        let isInternal: Bool
        /// An Android phone mounted by Droidmount (see Phones).
        var isPhone = false
        /// For network volumes: the address they were mounted from (smb://host/share).
        let remoteURL: URL?
        var id: URL { url }

        /// The protocol a network volume was mounted with: from its address, else from its file
        /// system type. Worked out once per refresh, off the main thread.
        var protocolName: String?

        nonisolated static func protocolName(remoteURL: URL?, mount: MountTable.Entry?) -> String? {
            switch remoteURL?.scheme?.lowercased() {
            case "smb", "cifs": return "SMB"
            case "nfs": return "NFS"
            case "http", "https": return "WebDAV"
            case "afp": return "AFP"
            case "ftp": return "FTP"
            case "sftp", "ssh": return "SFTP"
            default: break
            }
            guard let mount else { return nil }
            switch mount.type {
            case "smbfs": return "SMB"
            case "nfs": return "NFS"
            case "webdav": return "WebDAV"
            case "afpfs": return "AFP"
            case "ftp": return "FTP"
            default:
                // sshfs on macFUSE shows "user@host:/path" as its source.
                if mount.from.contains("@") && mount.from.contains(":") { return "SFTP" }
                return mount.type.isEmpty ? nil : mount.type.uppercased()
            }
        }
    }

    @Published private(set) var local: [Volume] = []
    @Published private(set) var network: [Volume] = []

    private init() {
        refresh()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
                     NSWorkspace.didRenameVolumeNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { VolumesStore.shared.refresh() }
            }
        }
    }

    /// A scan is running; another was asked for meanwhile; who waits for the next result.
    private var scanning = false
    private var again = false
    private var waiting: [@MainActor () -> Void] = []

    /// Reads the mounted volumes off the main thread: a share whose server sleeps can block
    /// every call that touches it for a minute, and the window must not freeze meanwhile.
    /// `then` runs on the main thread once the lists are up to date.
    func refresh(then: (@MainActor () -> Void)? = nil) {
        if let then { waiting.append(then) }
        guard !scanning else { again = true; return }
        scanning = true
        Task.detached(priority: .userInitiated) {
            let (loc, net) = VolumesStore.scan()
            await MainActor.run { VolumesStore.shared.finish(loc, net) }
        }
    }

    private func finish(_ loc: [Volume], _ net: [Volume]) {
        local = loc
        network = net
        ServerStore.shared.volumesChanged(net)
        scanning = false
        if again {
            // Something changed while this scan ran: scan again and let the waiting wait for it.
            again = false
            refresh()
            return
        }
        let done = waiting
        waiting = []
        for call in done { call() }
    }

    private nonisolated static func scan() -> ([Volume], [Volume]) {
        let keys: [URLResourceKey] = [
            .volumeLocalizedNameKey, .volumeIsLocalKey, .volumeIsEjectableKey, .volumeIsRemovableKey,
            .volumeIsInternalKey, .volumeURLForRemountingKey, .volumeIsBrowsableKey,
        ]
        let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        var loc: [Volume] = [], net: [Volume] = []
        let mounts = MountTable.entries()
        let phones = Phones.phoneVolumes(among: urls, mounts: mounts)
        Phones.setMountPoints(phones)
        for url in urls {
            let v = try? url.resourceValues(forKeys: Set(keys))
            if v?.volumeIsBrowsable == false { continue }
            var volume = Volume(
                url: url,
                name: v?.volumeLocalizedName ?? url.lastPathComponent,
                isLocal: v?.volumeIsLocal ?? true,
                isEjectable: (v?.volumeIsEjectable ?? false) || (v?.volumeIsRemovable ?? false),
                isInternal: v?.volumeIsInternal ?? false,
                remoteURL: v?.volumeURLForRemounting)
            volume.isPhone = phones.contains(url.path)
            if !volume.isLocal {
                volume.protocolName = Volume.protocolName(remoteURL: volume.remoteURL, mount: mounts[url.path])
            }
            if volume.isLocal { loc.append(volume) } else { net.append(volume) }
        }
        return (loc, net)
    }

    func eject(_ url: URL) {
        if Phones.contains(url) { Phones.eject(url); return }
        Task.detached {
            do {
                try NSWorkspace.shared.unmountAndEjectDevice(at: url)
            } catch {
                await MainActor.run { Alerts.error(String(localized: "Could not eject \(url.lastPathComponent)", comment: "%@ is a disk name"), error) }
            }
        }
    }
}

enum Alerts {
    @MainActor
    static func error(_ title: String, _ error: Error? = nil, detail: String? = nil) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = detail ?? error?.localizedDescription ?? ""
        alert.runModal()
    }

    /// Asks for one line of text; nil when cancelled.
    @MainActor
    static func ask(_ title: String, value: String, button: String = String(localized: "OK")) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: String(localized: "Cancel"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = value
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let text = field.stringValue.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}

/// Names given in the sidebar to things Bamboo does not save itself: servers found on the network
/// and shares mounted by another app. Keyed by "host:<name>" or "volume:<address>".
@MainActor
final class SidebarNames: ObservableObject {
    static let shared = SidebarNames()
    @Published private var names: [String: String]

    private init() { names = UserDefaults.standard.dictionary(forKey: "sidebarNames") as? [String: String] ?? [:] }

    func name(_ key: String, default original: String) -> String { names[key] ?? original }

    /// An empty name goes back to the original one.
    func set(_ key: String, _ name: String) {
        let clean = name.trimmingCharacters(in: .whitespaces)
        names[key] = clean.isEmpty ? nil : clean
        UserDefaults.standard.set(names, forKey: "sidebarNames")
    }
}

enum SidebarSection: String, CaseIterable, Identifiable {
    case favourites, recents, thisMac, cloud, remote, tags
    var id: String { rawValue }
    var title: String {
        switch self {
        case .favourites: return String(localized: "Favourites", comment: "Sidebar section")
        case .recents: return String(localized: "Recents (in Favourites)", comment: "Sidebar section")
        case .thisMac: return String(localized: "This Mac", comment: "Sidebar section")
        case .cloud: return String(localized: "Cloud", comment: "Sidebar section")
        case .remote: return String(localized: "Remote", comment: "Sidebar section: servers and network shares")
        case .tags: return String(localized: "Tags", comment: "Sidebar section")
        }
    }
}

/// A button that can sit in the one-pane header. Whatever is not chosen stays in the ≡ menu.
enum HeaderButton: String, CaseIterable, Identifiable {
    case search, newFolder, newTextFile, share, twoPanes, preview, hiddenFiles, reload, connect
    var id: String { rawValue }
    static let standard: [HeaderButton] = [.search, .newFolder, .share, .twoPanes, .preview, .hiddenFiles, .connect]
    var title: String {
        switch self {
        case .search: return String(localized: "Search")
        case .newFolder: return String(localized: "New Folder")
        case .newTextFile: return String(localized: "New Text File")
        case .share: return String(localized: "Share")
        case .twoPanes: return String(localized: "Two Panes")
        case .preview: return String(localized: "Preview", comment: "Header button that shows the preview pane")
        case .hiddenFiles: return String(localized: "Hidden Files")
        case .reload: return String(localized: "Reload")
        case .connect: return String(localized: "Connect to Server")
        }
    }
    var symbol: String {
        switch self {
        case .search: return "magnifyingglass"
        case .newFolder: return "folder.badge.plus"
        case .newTextFile: return "doc.badge.plus"
        case .share: return "square.and.arrow.up"
        case .twoPanes: return "rectangle.split.2x1"
        case .preview: return "sidebar.right"
        case .hiddenFiles: return "eye"
        case .reload: return "arrow.clockwise"
        case .connect: return "network"
        }
    }
}

/// The kernel's mount table. getmntinfo with MNT_NOWAIT answers from what the kernel already
/// knows, so unlike statfs or a file lookup it never waits for a server that does not answer.
enum MountTable {
    struct Entry: Sendable {
        let type: String
        /// What was mounted: //user@host/share, host:/path, a device.
        let from: String
    }

    /// Mount point path -> entry.
    static func entries() -> [String: Entry] {
        var list: UnsafeMutablePointer<statfs>?
        let n = getmntinfo(&list, MNT_NOWAIT)
        guard n > 0, let list else { return [:] }
        var result: [String: Entry] = [:]
        for i in 0..<Int(n) {
            result[string(list[i].f_mntonname)] = Entry(type: string(list[i].f_fstypename), from: string(list[i].f_mntfromname))
        }
        return result
    }

    static func isMountPoint(_ path: String) -> Bool { entries()[path] != nil }

    /// A path under /Volumes is usable when the volume it is on is mounted. Asked without touching
    /// the volume itself; elsewhere the file system is local and simply asked.
    static func isAvailable(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count >= 2, parts[0] == "Volumes" else { return FileManager.default.fileExists(atPath: path) }
        return isMountPoint("/Volumes/" + parts[1])
    }

    private static func string<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
