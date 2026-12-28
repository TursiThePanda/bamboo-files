import AppKit

/// What one window shows: its panes, their tabs and which ones are active.
struct WindowState: Codable {
    struct Pane: Codable {
        /// Tab addresses (absoluteString), left to right.
        var tabs: [String]
        var active: Int
        /// How each tab shows its folder, in the order of `tabs`. Missing in states saved up to 0.9.6.
        var looks: [Look]?
    }
    /// With one view for all folders a tab keeps its own while it is open, so two panes can differ.
    struct Look: Codable, Equatable {
        var view: String
        var group: String?
        var sort: SortOrder?
    }
    var panes: [Pane]
    var activePane: Int
    var dualPane: Bool

    /// The address kept for a tab. A search comes back as the folder it searched.
    static func address(of url: URL) -> String {
        if case .search(_, let folder) = VirtualLocation(url) { return folder.absoluteString }
        return url.absoluteString
    }

    /// The tab's address again, or nil when it is a local folder that is gone (an unplugged
    /// disk, a deleted folder). Server addresses are kept: they connect when the tab opens. So is a
    /// folder on a mounted disk, which is not asked: one that sleeps would hold up the start (#35).
    static func url(from address: String) -> URL? {
        guard let url = URL(string: address) else { return nil }
        if url.isFileURL && !MountTable.isAvailable(url.path) { return nil }
        return url
    }
}

/// Brings windows back with their folders and tabs after a quit.
///
/// macOS's own window restoration is off for Bamboo's windows (BambooApp), because it only
/// works when "Close windows when quitting an application" is off in System Settings, and the
/// two together would open every window twice. Instead, the open windows' states are written
/// to the defaults when the app quits or a window closes. At launch the first window takes the
/// first state and opens the next window, until all are back.
@MainActor
enum WindowRestore {
    private static let key = "windowStates"
    /// States not yet taken by a window since launch.
    private static var pending: [WindowState] = {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([WindowState].self, from: data)) ?? []
    }()
    /// Open windows in the order they were opened.
    private static var windows: [WindowModel] = []
    static var openWindows: [WindowModel] { windows }
    /// While quitting, closing windows must not drop their states.
    private static var quitting = false

    /// Called when a window appears. Returns true while more windows wait to be opened.
    static func register(_ window: WindowModel) -> Bool {
        windows.append(window)
        if !pending.isEmpty { window.restore(pending.removeFirst()) }
        return !pending.isEmpty
    }

    static func unregister(_ window: WindowModel) {
        guard !quitting else { return }
        windows.removeAll { $0 === window }
        save()
    }

    static func appWillQuit() {
        save()
        quitting = true
    }

    private static func save() {
        // Windows still waiting to be reopened are kept, so a quit during launch loses nothing.
        let states = windows.map(\.state) + pending
        if let data = try? JSONEncoder().encode(states) { UserDefaults.standard.set(data, forKey: key) }
    }
}
