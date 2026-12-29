import AppKit
import Combine

/// Cloud drives the Mac already syncs: iCloud Drive, and every File Provider drive (Google Drive,
/// Dropbox, OneDrive, Box, pCloud, Nextcloud...) in ~/Library/CloudStorage. Their own apps do the
/// syncing; Bamboo only shows them as places in the sidebar, so no protocol of their own is needed.
@MainActor
final class CloudDrives: ObservableObject {
    static let shared = CloudDrives()

    struct Drive: Identifiable, Hashable {
        let url: URL
        let name: String
        var id: URL { url }
        @MainActor var isICloud: Bool { url == CloudDrives.iCloudDrive }
        /// The icon of the app that syncs the drive, if it is installed. Taken from the app on
        /// this Mac, so Bamboo ships no one else's logo.
        @MainActor var appIcon: NSImage? { CloudDrives.appIcon(provider: url.lastPathComponent) }
    }

    /// CloudStorage folder prefix -> bundle ids of the provider's Mac app (direct download first,
    /// then the App Store build where it differs).
    private static let apps: [String: [String]] = [
        "GoogleDrive": ["com.google.drivefs"],
        "Dropbox": ["com.getdropbox.dropbox"],
        "OneDrive": ["com.microsoft.OneDrive", "com.microsoft.OneDrive-mac"],
        "Box": ["com.box.desktop"],
        "pCloudDrive": ["com.pcloud.pcloud.macos"],
        "Nextcloud": ["com.nextcloud.desktopclient"],
        "ProtonDrive": ["ch.protonmail.drive"],
    ]
    /// Misses are kept too: the sidebar asks on every redraw, and each lookup asks LaunchServices.
    private static var appIcons: [String: NSImage?] = [:]

    static func appIcon(provider folder: String) -> NSImage? {
        let prefix = String(folder.split(separator: "-", maxSplits: 1).first ?? "")
        if let hit = appIcons[prefix] { return hit }
        let app = apps[prefix]?.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
        let image = app.map { NSWorkspace.shared.icon(forFile: $0.path) }
        appIcons[prefix] = .some(image)
        return image
    }

    @Published private(set) var drives: [Drive] = []
    private var watcher: DispatchSourceFileSystemObject?

    private static let home = FileManager.default.homeDirectoryForCurrentUser
    static let cloudStorage = home.appendingPathComponent("Library/CloudStorage")
    static let iCloudDrive = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")

    private init() {
        refresh()
        watch()
    }

    func refresh() {
        var list: [Drive] = []
        if FileManager.default.fileExists(atPath: Self.iCloudDrive.path) {
            list.append(Drive(url: Self.iCloudDrive, name: "iCloud Drive"))
        }
        let folders = (try? FileManager.default.contentsOfDirectory(at: Self.cloudStorage, includingPropertiesForKeys: nil,
                                                                    options: .skipsHiddenFiles)) ?? []
        for folder in folders.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            list.append(Drive(url: folder, name: Self.name(folder.lastPathComponent)))
        }
        if list != drives { drives = list }
    }

    func drive(at url: URL) -> Drive? {
        let path = url.plainPath
        return drives.first { $0.url.plainPath == path }
    }

    /// "GoogleDrive-jan@example.com" -> "Google Drive (jan@example.com)", "OneDrive-Personal" ->
    /// "OneDrive (Personal)", "Dropbox" -> "Dropbox".
    static func name(_ folder: String) -> String {
        let parts = folder.split(separator: "-", maxSplits: 1).map(String.init)
        let known = ["GoogleDrive": "Google Drive", "OneDrive": "OneDrive", "Dropbox": "Dropbox", "Box": "Box",
                     "pCloudDrive": "pCloud", "Nextcloud": "Nextcloud", "ProtonDrive": "Proton Drive"]
        // A name of hyphens only has no parts; it ended the app at every start (#181).
        guard let first = parts.first else { return folder }
        let provider = known[first] ?? first
        return parts.count == 2 ? "\(provider) (\(parts[1]))" : provider
    }

    /// A drive appears in CloudStorage when its app is set up and goes when it signs out.
    private func watch() {
        try? FileManager.default.createDirectory(at: Self.cloudStorage, withIntermediateDirectories: true)
        let fd = open(Self.cloudStorage.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { CloudDrives.shared.refresh() } }
        source.setCancelHandler { close(fd) }
        source.resume()
        watcher = source
    }
}
