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
    /// What opens a picture on double-click or Return: "bamboo" (the built-in viewer), "system"
    /// (the default app macOS has for its type) or the path of an app.
    @Published var imageApp: String { didSet { defaults.set(imageApp, forKey: "imageApp") } }
    /// The image viewer fills its background with the picture's colours, blurred, instead of black.
    @Published var viewerGlass: Bool { didSet { defaults.set(viewerGlass, forKey: "viewerGlass") } }
    @Published var s3PartMB: Int { didSet { defaults.set(s3PartMB, forKey: "s3PartMB") } }
    /// Storage class of files uploaded to S3 ("STANDARD", "STANDARD_IA", ...).
    @Published var s3StorageClass: String { didSet { defaults.set(s3StorageClass, forKey: "s3StorageClass") } }
    /// The S3 client runs off the main thread and reads these straight from UserDefaults.
    nonisolated static var sharedS3PartMB: Int { (UserDefaults.standard.object(forKey: "s3PartMB") as? Int) ?? 64 }
    nonisolated static var sharedS3StorageClass: String { UserDefaults.standard.string(forKey: "s3StorageClass") ?? "STANDARD" }
    /// Sidebar sections switched off in Settings.
    @Published var hiddenSections: Set<String> { didSet { defaults.set(Array(hiddenSections), forKey: "hiddenSections") } }
    /// Sidebar sections folded by clicking their title. Shared by all windows and kept across launches.
    @Published var collapsedSections: Set<String> { didSet { defaults.set(Array(collapsedSections), forKey: "collapsedSections") } }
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
        // Search results never ask for a remembered view; older versions stored one per search.
        folderViews = (defaults.dictionary(forKey: "folderViews") as? [String: String] ?? [:])
            .filter { !$0.key.hasPrefix("bamboo://search") }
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
        imageApp = defaults.string(forKey: "imageApp") ?? "bamboo"
        viewerGlass = defaults.object(forKey: "viewerGlass") as? Bool ?? true
        s3StorageClass = defaults.string(forKey: "s3StorageClass") ?? "STANDARD"
        appColor = defaults.string(forKey: "appColor") ?? "folder"
        hiddenSections = Set(defaults.stringArray(forKey: "hiddenSections") ?? [])
        collapsedSections = Set(defaults.stringArray(forKey: "collapsedSections") ?? [])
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
        // A search shows its folder's view (TabModel.go), so nothing is kept for its address.
        if case .search = VirtualLocation(url) { return }
        // The list is written whole on every change and grew by one folder each time, for good.
        // Past 2000 folders the ones set to the default view go: they read the same without an entry.
        if folderViews.count >= 2000 {
            folderViews = folderViews.filter { $0.value != defaultViewMode.rawValue }
        }
        folderViews[url.absoluteString] = mode.rawValue
        defaults.set(folderViews, forKey: "folderViews")
    }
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
    case favourites, recents, thisMac, cloud, remote, tags, searches
    var id: String { rawValue }
    var title: String {
        switch self {
        case .favourites: return String(localized: "Favourites", comment: "Sidebar section")
        case .recents: return String(localized: "Recents (in Favourites)", comment: "Sidebar section")
        case .thisMac: return String(localized: "This Mac", comment: "Sidebar section")
        case .cloud: return String(localized: "Cloud", comment: "Sidebar section")
        case .remote: return String(localized: "Remote", comment: "Sidebar section: servers and network shares")
        case .tags: return String(localized: "Tags", comment: "Sidebar section")
        case .searches: return String(localized: "Searches", comment: "Sidebar section: saved searches")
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
