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
    /// Off: one view, sort order and grouping for all folders; a tab keeps its own while it goes through
    /// folders and a new one starts with the last choice. On: each folder remembers its own. What folders
    /// remembered stays saved while this is off (David, 2026-12-28).
    @Published var viewPerFolder: Bool { didSet { defaults.set(viewPerFolder, forKey: "viewPerFolder") } }
    /// The last choice made while all folders share one.
    private var sharedView: ViewMode?
    private var sharedGrouping: GroupKey?
    private var folderViews: [String: String]
    /// Sort orders by folder address, encoded as `sortOrder` is; the others use `sortOrder`.
    private var folderSorts: [String: Data]
    /// Folders shown in groups (Group By), by their address; the others have none.
    private var folderGroups: [String: String]
    /// Icon size in Details, Columns and List (points); pinch or ⌘+ / ⌘- changes it.
    @Published var listIconSize: CGFloat { didSet { defaults.set(Double(listIconSize), forKey: "listIconSize") } }
    /// Icon size in the icons grid.
    @Published var gridIconSize: CGFloat { didSet { defaults.set(Double(gridIconSize), forKey: "gridIconSize") } }
    /// Dates in the details list as "Today at 15:25" (on) or always as digits that line up (off).
    @Published var relativeDates: Bool { didSet { defaults.set(relativeDates, forKey: "relativeDates") } }
    /// Highlight colour: an AppColor raw value ("folder" follows the macOS folder colour).
    /// The path in the header: arrows, a stalk of bamboo or dividing lines. Arrows until another look is
    /// chosen, so an update changes nobody's header.
    @Published var pathLook: PathLook { didSet { defaults.set(pathLook.rawValue, forKey: "pathLook") } }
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
    /// Server files opened in an app go back to the server whenever they are saved.
    @Published var uploadEditedFiles: Bool { didSet { defaults.set(uploadEditedFiles, forKey: "uploadEditedFiles") } }
    /// Bundle id of the app Open in Terminal uses; the Mac's own Terminal by default.
    @Published var terminalApp: String { didSet { defaults.set(terminalApp, forKey: "terminalApp") } }
    /// What opens a picture on double-click or Return: "bamboo" (the built-in viewer), "system"
    /// (the default app macOS has for its type) or the path of an app.
    @Published var imageApp: String { didSet { defaults.set(imageApp, forKey: "imageApp") } }
    /// Picture types (identifiers) given an app in Get Info: they open in the default app macOS has
    /// for them, whatever `imageApp` says.
    @Published var ownAppPictureTypes: Set<String> { didSet { defaults.set(ownAppPictureTypes.sorted(), forKey: "ownAppPictureTypes") } }
    /// The image viewer fills its background with the picture's colours, blurred, instead of black.
    @Published var viewerGlass: Bool { didSet { defaults.set(viewerGlass, forKey: "viewerGlass") } }
    /// Sidebar sections switched off in Settings.
    @Published var hiddenSections: Set<String> { didSet { defaults.set(Array(hiddenSections), forKey: "hiddenSections") } }
    /// Sidebar sections folded by clicking their title. Shared by all windows and kept across launches.
    @Published var collapsedSections: Set<String> { didSet { defaults.set(Array(collapsedSections), forKey: "collapsedSections") } }
    /// Buttons added to the one-pane header, in order, between View and Two Panes. None by default.
    @Published var headerButtons: [HeaderButton] { didSet { defaults.set(headerButtons.map(\.rawValue), forKey: "headerExtras") } }
    /// Width of one column in the Columns view, shared by all of them.
    @Published var browserColumnWidth: CGFloat { didSet { defaults.set(Double(browserColumnWidth), forKey: "browserColumnWidth") } }
    nonisolated static let browserColumnRange: ClosedRange<CGFloat> = 140...600

    /// On This Network in `collapsedSections`. Not a `SidebarSection`: it is shown and hidden with Servers.
    static let networkSection = "network"

    func shows(_ section: SidebarSection) -> Bool { !hiddenSections.contains(section.rawValue) }

    static let listIconRange: ClosedRange<CGFloat> = 16...64
    static let gridIconRange: ClosedRange<CGFloat> = 32...256

    /// Scales the icon size of a view by `factor`, inside its range.
    func zoomIcons(_ mode: ViewMode, by factor: CGFloat) {
        if mode == .icons { gridIconSize = (gridIconSize * factor).clamped(to: Self.gridIconRange) }
        else { listIconSize = (listIconSize * factor).clamped(to: Self.listIconRange) }
    }

    /// One step of ⌘+ / ⌘-: the next size in a fixed ladder.
    func stepIcons(_ mode: ViewMode, bigger: Bool) {
        let ladder: [CGFloat] = mode == .icons ? [32, 48, 64, 96, 128, 176, 256] : [16, 20, 24, 32, 40, 48, 64]
        let current = mode == .icons ? gridIconSize : listIconSize
        let next = bigger ? ladder.first { $0 > current + 0.5 } ?? ladder.last! : ladder.last { $0 < current - 0.5 } ?? ladder.first!
        if mode == .icons { gridIconSize = next } else { listIconSize = next }
    }

    /// What folders in the Icons view show of what is in them.
    @Published var folderPreviews: FolderPreviewStyle { didSet { defaults.set(folderPreviews.rawValue, forKey: "folderPreviews") } }

    /// Optional columns, in table order. Name is always shown; Date Last Opened only in Recents.
    static let optionalColumns: [SortKey] = [.modified, .created, .added, .size, .kind, .permissions, .owner, .group]

    private init() {
        showHidden = defaults.bool(forKey: "showHidden")
        defaultViewMode = ViewMode(rawValue: defaults.string(forKey: "defaultViewMode") ?? "") ?? .details
        viewPerFolder = defaults.bool(forKey: "viewPerFolder")
        sharedView = defaults.string(forKey: "sharedView").flatMap(ViewMode.init(rawValue:))
        sharedGrouping = defaults.string(forKey: "sharedGrouping").flatMap(GroupKey.init(rawValue:))
        folderSorts = defaults.dictionary(forKey: "folderSorts") as? [String: Data] ?? [:]
        // Search results never ask for a remembered view; older versions stored one per search.
        folderViews = (defaults.dictionary(forKey: "folderViews") as? [String: String] ?? [:])
            .filter { !$0.key.hasPrefix("bamboo://search") }
        folderGroups = defaults.dictionary(forKey: "folderGroups") as? [String: String] ?? [:]
        listIconSize = CGFloat(defaults.object(forKey: "listIconSize") as? Double ?? 16).clamped(to: Self.listIconRange)
        gridIconSize = CGFloat(defaults.object(forKey: "gridIconSize") as? Double ?? 64).clamped(to: Self.gridIconRange)
        folderPreviews = FolderPreviewStyle(rawValue: defaults.string(forKey: "folderPreviews") ?? "") ?? .open
        relativeDates = defaults.bool(forKey: "relativeDates")
        archiveFormat = defaults.string(forKey: "archiveFormat") ?? "zip"
        trashArchiveAfterExtract = defaults.bool(forKey: "trashArchiveAfterExtract")
        extractOnOpen = defaults.bool(forKey: "extractOnOpen")
        encryptArchiveNames = defaults.object(forKey: "encryptArchiveNames") as? Bool ?? true
        rememberArchivePasswords = defaults.bool(forKey: "rememberArchivePasswords")
        archiveSplitMB = defaults.object(forKey: "archiveSplitMB") as? Double ?? 100
        uploadEditedFiles = defaults.object(forKey: "uploadEditedFiles") as? Bool ?? true
        terminalApp = defaults.string(forKey: "terminalApp") ?? Terminals.appleTerminal
        imageApp = defaults.string(forKey: "imageApp") ?? "bamboo"
        ownAppPictureTypes = Set(defaults.stringArray(forKey: "ownAppPictureTypes") ?? [])
        viewerGlass = defaults.object(forKey: "viewerGlass") as? Bool ?? true
        pathLook = PathLook(rawValue: defaults.string(forKey: "pathLook") ?? "") ?? .arrows
        appColor = defaults.string(forKey: "appColor") ?? "folder"
        hiddenSections = Set(defaults.stringArray(forKey: "hiddenSections") ?? [])
        var folded = Set(defaults.stringArray(forKey: "collapsedSections") ?? [])
        // Up to 0.9.6 On This Network folded together with Servers. Once: what was folded stays folded.
        if !defaults.bool(forKey: "networkFoldsAlone") {
            if folded.contains(SidebarSection.remote.rawValue) {
                folded.insert(Self.networkSection)
                defaults.set(Array(folded), forKey: "collapsedSections")
            }
            defaults.set(true, forKey: "networkFoldsAlone")
        }
        collapsedSections = folded
        headerButtons = HeaderButton.saved(defaults.stringArray(forKey: "headerExtras"), before: defaults.stringArray(forKey: "headerButtons"))
        browserColumnWidth = CGFloat(defaults.object(forKey: "browserColumnWidth") as? Double ?? 220).clamped(to: Self.browserColumnRange)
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
        guard viewPerFolder else { return sharedView ?? defaultViewMode }
        return folderViews[url.absoluteString].flatMap(ViewMode.init(rawValue:)) ?? defaultViewMode
    }

    func sortOrder(for url: URL) -> SortOrder {
        guard viewPerFolder, let data = folderSorts[url.absoluteString] else { return sortOrder }
        return (try? JSONDecoder().decode(SortOrder.self, from: data)) ?? sortOrder
    }

    func setSortOrder(_ order: SortOrder, for url: URL) {
        guard viewPerFolder else { sortOrder = order; return }
        guard let data = try? JSONEncoder().encode(order) else { return }
        // Trimmed as folderViews is: an entry equal to the shared one reads the same without it.
        if folderSorts.count >= 2000 {
            let same = try? JSONEncoder().encode(sortOrder)
            folderSorts = folderSorts.filter { $0.value != same }
        }
        folderSorts[url.absoluteString] = data
        defaults.set(folderSorts, forKey: "folderSorts")
    }

    func grouping(for url: URL) -> GroupKey? {
        guard viewPerFolder else { return sharedGrouping }
        return folderGroups[url.absoluteString].flatMap(GroupKey.init(rawValue:))
    }

    func setGrouping(_ key: GroupKey?, for url: URL) {
        guard viewPerFolder else {
            sharedGrouping = key
            defaults.set(key?.rawValue, forKey: "sharedGrouping")
            return
        }
        // As with the view: a search shows its folder's.
        if case .search = VirtualLocation(url) { return }
        folderGroups[url.absoluteString] = key?.rawValue
        defaults.set(folderGroups, forKey: "folderGroups")
    }

    func setViewMode(_ mode: ViewMode, for url: URL) {
        guard viewPerFolder else {
            sharedView = mode
            defaults.set(mode.rawValue, forKey: "sharedView")
            return
        }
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
        case .remote: return String(localized: "Servers", comment: "Sidebar section: servers and network shares")
        case .tags: return String(localized: "Tags", comment: "Sidebar section")
        case .searches: return String(localized: "Searches", comment: "Sidebar section: saved searches")
        }
    }
}

/// A button that can be added to the one-pane header (Settings > View). +, View and Two Panes are
/// always there; everything here is in the menu bar as well.
enum HeaderButton: String, CaseIterable, Identifiable {
    case newTab, share, reload, preview, connect
    var id: String { rawValue }

    /// `before`: the list that versions up to 0.9.6 kept, when every button of the header could be
    /// chosen. It was written only when somebody changed it, so what is left of a list of their own stays.
    /// The default list, also saved by Restore Defaults, asks for nothing.
    static func saved(_ now: [String]?, before: [String]?) -> [HeaderButton] {
        if let now { return now.compactMap(HeaderButton.init(rawValue:)) }
        guard let before, before != ["search", "newFolder", "share", "twoPanes", "preview", "hiddenFiles", "connect"] else { return [] }
        return before.compactMap(HeaderButton.init(rawValue:))
    }
    var title: String {
        switch self {
        case .newTab: return String(localized: "New Tab")
        case .share: return String(localized: "Share")
        case .preview: return String(localized: "Preview", comment: "Header button that shows the preview pane")
        case .reload: return String(localized: "Reload")
        case .connect: return String(localized: "Connect to Server")
        }
    }
    var symbol: String {
        switch self {
        case .newTab: return "plus.square.on.square"
        case .share: return "square.and.arrow.up"
        case .preview: return "sidebar.right"
        case .reload: return "arrow.clockwise"
        case .connect: return "network"
        }
    }
}
