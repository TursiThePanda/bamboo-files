import AppKit
import SwiftUI

/// ssh starts Bamboo's own executable to ask for passwords (Askpass.swift); otherwise the app runs.
@main
enum Main {
    static func main() {
        // A write to a pipe whose reader ended (ssh after a dropped connection, 7zz) must give
        // EPIPE, not kill the whole app with SIGPIPE.
        signal(SIGPIPE, SIG_IGN)
        if Askpass.isAskpassRun { Askpass.run() }
        BambooApp.main()
    }
}

struct BambooApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup("Bamboo Files", id: "browser") {
            MainView()
        }
        .defaultSize(width: 1100, height: 700)
        // Folders and reveals from other apps open as tabs in a window that is already there
        // (ExternalOpen); SwiftUI would otherwise open a new window for every one of them.
        .handlesExternalEvents(matching: [])
        .commands {
            BambooCommands()
            UpdateCommands()
            HelpCommands()
            // Show Sidebar / Hide Sidebar (⌃⌘S) in the View menu.
            SidebarCommands()
        }

        SwiftUI.Settings { SettingsView() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // Bamboo has its own tabs in each pane. The system's window tabs added a second set of
        // tab commands to the View and Window menus (Show Tab Bar, Merge All Windows...).
        NSWindow.allowsAutomaticWindowTabbing = false
        MainActor.assumeIsolated { ExternalOpen.shared.installHandlers() }
    }

    /// A folder opened with Bamboo from another app (`open -a "Bamboo Files" ~/x`, Open With, or
    /// any folder once Bamboo is the default for folders). A file is shown selected in its folder.
    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            for url in urls where url.isFileURL {
                let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                ExternalOpen.shared.add(isFolder ? .folder(url) : .reveal([url]))
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { PhoneService.shared.appWillQuit() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            _ = VolumesStore.shared
            _ = Updater.shared
            NSApp.registerUserInterfaceItemSearchHandler(HelpSearch.shared)
            MountKeeper.shared.start()
            PhoneService.shared.apply()
            _ = PhoneDetector.shared
            // After the window is up, so the question does not come before the app.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                MainActor.assumeIsolated { FileAccess.offerOnce() }
            }
        }
    }
}

struct MainView: View {
    @MainActor static var openedLaunchAddress = false

    /// Folders and reveals from other apps: each opens in a new tab of this window.
    private func takeExternalOpens() {
        for request in ExternalOpen.shared.take() {
            switch request {
            case .folder(let url):
                window.activePane.newTab(url)
            case .reveal(let urls):
                // Apps send folders with a trailing slash; the list holds normalized addresses.
                let items = urls.map(\.normalized)
                let folder = items[0].deletingLastPathComponent().normalized
                window.activePane.newTab(folder)
                window.activeTab.selection = Set(items.filter { $0.deletingLastPathComponent().normalized == folder })
            }
        }
    }
    @StateObject private var window = WindowModel()
    @ObservedObject private var settings = Settings.shared
    @ObservedObject private var iconTint = IconTint.shared
    @State private var connectAddress: String?
    @AppStorage("showPreview") private var showPreview = false
    /// The preview pane's width, kept between launches.
    @AppStorage("previewWidth") private var previewWidth: Double = 320
    /// Width of the area right of the sidebar; the header's address bar is sized from it.
    @State private var detailWidth: CGFloat = 900
    /// With the sidebar hidden, the window buttons and the sidebar button share the header row.
    @State private var sidebarVisibility: NavigationSplitViewVisibility = .all
    /// Where the divider between two panes is, in window coordinates; the header lines up with it.
    @State private var dividerX: CGFloat = 0
    // Kept between launches (SceneStorage is only restored with macOS window restoration).
    @AppStorage("dualPane") private var storedDualPane = false

    var body: some View {
        NavigationSplitView(columnVisibility: $sidebarVisibility) {
            Sidebar(window: window)
                .navigationSplitViewColumnWidth(min: 170, ideal: 210, max: 320)
        } detail: {
            VStack(spacing: 0) {
                PreviewSplit(showPreview: showPreview, width: $previewWidth,
                             mainMinWidth: window.dualPane ? 641 : 320) {
                    PaneSplit(window: window) { dividerX = $0 }
                } preview: {
                    PreviewPane(tab: window.activeTab)
                }
                OperationsBar()
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { detailWidth = $0 }
        }
        .background(WindowTitle(tab: window.activeTab))
        .background(WindowAccessor { w in
            NavigationGestures.register(w, model: window)
        })
        // The address bars are in the header, so the title would only repeat them.
        .toolbar(removing: .title)
        .toolbar {
            // The whole header row is Bamboo's own, so every gap and margin is fixed and only
            // the address bars change with the window width. (System toolbar groups keep their
            // own spacing and would not line up with it.)
            ToolbarItem(placement: .navigation) {
                Group {
                    if window.dualPane {
                        // Two panes: an address bar above each pane, the buttons in one menu.
                        DualHeaderBar(window: window, dividerX: dividerX) {
                            // The same as one pane: the two-panes button, then the ≡ menu in
                            // a capsule of its own.
                            HStack(spacing: HeaderBar<EmptyView>.gap) {
                                twoPanesButton.headerCapsule()
                                HeaderMenu(window: window, tab: window.activeTab, showPreview: $showPreview,
                                           connect: openConnect)
                                    .headerCapsule()
                            }
                        }
                    } else {
                        let pane = window.activePane
                        HeaderBar(tab: window.activeTab,
                                  newTab: pane.tabs.count > 1 ? nil : { pane.newTab(); window.focus(pane) }) {
                            actionButtons()
                        }
                    }
                }
                .frame(width: max(560, detailWidth - BambooHeader.reserved
                                   - (sidebarVisibility == .detailOnly ? BambooHeader.sidebarHiddenInset : 0)),
                       alignment: .leading)
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .sheet(isPresented: $window.showConnectSheet) {
            ConnectSheet(window: window, address: connectAddress)
        }
        .onReceive(NotificationCenter.default.publisher(for: .connectAddress)) { note in
            guard let address = note.object as? String else { return }
            window.editingServer = nil
            connectAddress = address
            window.showConnectSheet = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .togglePreview)) { _ in showPreview.toggle() }
        .onReceive(NotificationCenter.default.publisher(for: .externalOpen)) { _ in takeExternalOpens() }
        .onDisappear { ExternalOpen.shared.openWindows -= 1 }
        .onAppear {
            ExternalOpen.shared.openWindows += 1
            window.dualPane = storedDualPane
            takeExternalOpens()
            // `open "Bamboo Files.app" --args -open sftp://host/~` (or a path) opens it in the first window.
            if let address = UserDefaults.standard.string(forKey: "open"), !MainView.openedLaunchAddress {
                MainView.openedLaunchAddress = true
                if !address.contains("://") {
                    window.open(URL(fileURLWithPath: (address as NSString).expandingTildeInPath))
                } else if let url = URL(string: address) {
                    window.open(url)
                }
            }
        }
        .onChange(of: window.dualPane) { _, now in storedDualPane = now }
        .focusedSceneValue(\.windowModel, window)
        // Controls take the folder colour too, so the whole app matches the folders.
        .tint(Color(nsColor: iconTint.color))
    }
}

/// Keeps the window title on the active tab's folder.

extension MainView {
    /// The one-pane header's buttons: the ones chosen in Settings in one capsule, then the ≡ menu
    /// with everything in a capsule of its own (David 2026-12-05).
    @ViewBuilder
    func actionButtons() -> some View {
        HStack(spacing: HeaderBar<EmptyView>.gap) {
            if !settings.headerButtons.isEmpty {
                HStack(spacing: 0) {
                    ForEach(settings.headerButtons) { button in headerButton(button) }
                }
                .headerCapsule()
            }
            HeaderMenu(window: window, tab: window.activeTab, showPreview: $showPreview, connect: openConnect)
                .headerCapsule()
        }
    }

    @ViewBuilder
    func headerButton(_ button: HeaderButton) -> some View {
        let tab = window.activeTab
        switch button {
        case .search:
            Button { tab.searchText == nil ? tab.startSearch() : tab.endSearch() } label: { HeaderSymbol(button.symbol, label: button.title) }
                .buttonStyle(HeaderIconButtonStyle(selected: tab.searchText != nil))
                .disabled(!tab.canSearch)
                .help(tab.canSearch ? Tips.search : Tips.searchNotHere)
        case .newFolder:
            Button { FileActions.newFolder(in: tab) } label: { HeaderSymbol(button.symbol, label: button.title) }
                .buttonStyle(HeaderIconButtonStyle())
                .disabled(tab.isVirtual)
                .help(Tips.newFolder)
        case .newTextFile:
            Button { FileActions.newTextFile(in: tab) } label: { HeaderSymbol(button.symbol, label: button.title) }
                .buttonStyle(HeaderIconButtonStyle())
                .disabled(tab.isVirtual)
                .help(Tips.newTextFile)
        case .share:
            ShareButton(tab: tab)
        case .twoPanes:
            twoPanesButton
        case .preview:
            Button { showPreview.toggle() } label: { HeaderSymbol(button.symbol, label: button.title) }
                .buttonStyle(HeaderIconButtonStyle(selected: showPreview))
                .help(showPreview ? Tips.previewOff : Tips.previewOn)
        case .hiddenFiles:
            Button { settings.showHidden.toggle() } label: { HeaderSymbol(button.symbol, label: button.title) }
                .buttonStyle(HeaderIconButtonStyle(selected: settings.showHidden))
                .help(settings.showHidden ? Tips.hiddenOff : Tips.hiddenOn)
        case .reload:
            Button { tab.reload() } label: { HeaderSymbol(button.symbol, label: button.title) }
                .buttonStyle(HeaderIconButtonStyle())
                .help(Tips.reload)
        case .connect:
            Button(action: openConnect) { HeaderSymbol(button.symbol, label: String(localized: "Connect")) }
                .buttonStyle(HeaderIconButtonStyle())
                .help(Tips.connect)
        }
    }

    var twoPanesButton: some View {
        Button { window.dualPane.toggle() } label: { HeaderSymbol("rectangle.split.2x1", label: String(localized: "Two Panes")) }
            .buttonStyle(HeaderIconButtonStyle(selected: window.dualPane))
            .help(window.dualPane ? Tips.onePane : Tips.twoPanes)
    }

    func openConnect() {
        window.editingServer = nil
        connectAddress = nil
        window.showConnectSheet = true
    }
}

/// The two-pane header's menu: everything the one-pane header has as buttons, for the active pane.
struct HeaderMenu: View {
    @ObservedObject var window: WindowModel
    @ObservedObject var tab: TabModel
    @Binding var showPreview: Bool
    let connect: () -> Void
    @ObservedObject private var settings = Settings.shared

    var body: some View {
        HeaderIcon {
            Menu {
                Picker("View", selection: Binding(get: { tab.viewMode }, set: { tab.setViewMode($0) })) {
                    ForEach(ViewMode.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
                .pickerStyle(.inline)
                Menu("Sort By") {
                    Picker("Sort By", selection: Binding(get: { tab.sortOrder.key }, set: { tab.sortOrder.key = $0 })) {
                        ForEach(sortKeys) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                    Divider()
                    Picker("Order", selection: Binding(get: { tab.sortOrder.ascending }, set: { tab.sortOrder.ascending = $0 })) {
                        Text("Ascending").tag(true)
                        Text("Descending").tag(false)
                    }
                    .pickerStyle(.inline)
                }
                ColumnsMenu(pane: window.activePaneIndex)
                Divider()
                Button { tab.startSearch() } label: { Label("Search", systemImage: "magnifyingglass") }
                    .disabled(!tab.canSearch)
                Button { window.activePane.newTab() } label: { Label("New Tab", systemImage: "plus.square.on.square") }
                Button { FileActions.newFolder(in: tab) } label: { Label("New Folder", systemImage: "folder.badge.plus") }
                    .disabled(tab.isVirtual)
                Button { FileActions.newTextFile(in: tab) } label: { Label("New Text File", systemImage: "doc.badge.plus") }
                    .disabled(tab.isVirtual)
                Button { tab.reload() } label: { Label("Reload", systemImage: "arrow.clockwise") }
                ShareLink(items: tab.selectedURLs) { Label("Share", systemImage: "square.and.arrow.up") }
                    .disabled(tab.selectedURLs.isEmpty)
                Divider()
                Toggle(isOn: $showPreview) { Label("Preview", systemImage: "sidebar.right") }
                Toggle(isOn: $settings.showHidden) { Label("Hidden Files", systemImage: "eye") }
                Toggle(isOn: $window.dualPane) { Label("Two Panes", systemImage: "rectangle.split.2x1") }
                Divider()
                Button(action: connect) { Label("Connect to Server…", systemImage: "network") }
                SettingsLink { Label("Settings…", systemImage: "gearshape") }
            } label: {
                // The whole slot opens the menu, not only the small glyph in its middle.
                HeaderSymbol("line.3.horizontal", label: String(localized: "Menu")).headerSlot()
            }
            .menuIndicator(.hidden)
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
        }
        .help(Tips.menu)
    }

    private var sortKeys: [SortKey] {
        if case .recents = VirtualLocation(tab.url) { return SortKey.allCases }
        return SortKey.folderKeys
    }
}

private struct WindowTitle: View {
    @ObservedObject var tab: TabModel
    var body: some View { Color.clear.navigationTitle(tab.title).navigationSubtitle(tab.url.displayPath) }
}

/// Jobs in the copy queue, shown at the bottom of the window while they run.
struct OperationsBar: View {
    @ObservedObject private var queue = FileQueue.shared

    var body: some View {
        let jobs = queue.jobs
        if !jobs.isEmpty {
            VStack(spacing: 0) {
                Divider()
                ForEach(jobs) { job in JobRow(job: job) }
            }
            .background(.bar)
        }
    }
}

private struct JobRow: View {
    @ObservedObject var job: FileJob

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(job.title).font(.callout).lineLimit(1)
                switch job.state {
                case .waiting: Text("Waiting").font(.caption).foregroundStyle(.secondary)
                case .done: Text("Done").font(.caption).foregroundStyle(.green)
                case .cancelled: Text("Cancelled").font(.caption).foregroundStyle(.secondary)
                case .failed(let message): Text(message).font(.caption).foregroundStyle(.red).lineLimit(2)
                case .running, .paused:
                    ProgressView(value: job.fraction)
                    Text(detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            if !job.isFinished {
                Button { FileQueue.shared.setPaused(job, job.state != .paused) } label: { Image(systemName: job.state == .paused ? "play.fill" : "pause.fill") }
                    .help(job.state == .paused ? "Resume" : "Pause")
                Button { FileQueue.shared.cancel(job) } label: { Image(systemName: "xmark.circle.fill") }
                    .help("Cancel")
            } else {
                Button { FileQueue.shared.clearFinished() } label: { Image(systemName: "xmark") }.help("Remove from the list")
            }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private var detail: String {
        var parts: [String] = []
        if job.totalBytes > 0 {
            let done = Format.size.string(fromByteCount: job.doneBytes)
            let total = Format.size.string(fromByteCount: job.totalBytes)
            parts.append(String(localized: "\(done) of \(total)", comment: "Copy progress: bytes done of bytes in total, e.g. 1.2 GB of 4 GB."))
        }
        if job.bytesPerSecond > 0 { parts.append(String(localized: "\(Format.size.string(fromByteCount: Int64(job.bytesPerSecond)))/s", comment: "Copy speed, e.g. 50 MB/s.")) }
        if job.bytesPerSecond > 0, job.totalBytes > job.doneBytes {
            let seconds = Double(job.totalBytes - job.doneBytes) / job.bytesPerSecond
            parts.append(String(localized: "about \(Self.duration.string(from: seconds) ?? "") left", comment: "Time left for a copy, e.g. about 2m 10s left."))
        }
        if job.state == .paused { parts.append(String(localized: "paused", comment: "A copy job's state in its progress line.")) }
        if !job.currentName.isEmpty { parts.append(job.currentName) }
        return parts.joined(separator: " · ")
    }

    private static let duration: DateComponentsFormatter = {
        let f = DateComponentsFormatter()
        f.unitsStyle = .abbreviated
        f.allowedUnits = [.hour, .minute, .second]
        f.maximumUnitCount = 2
        return f
    }()
}

extension Notification.Name {
    static let togglePreview = Notification.Name("BambooTogglePreview")
}

struct WindowModelKey: FocusedValueKey { typealias Value = WindowModel }

extension FocusedValues {
    var windowModel: WindowModel? {
        get { self[WindowModelKey.self] }
        set { self[WindowModelKey.self] = newValue }
    }
}

/// Menu bar commands. They act on the window in front.
struct BambooCommands: Commands {
    @FocusedValue(\.windowModel) private var window

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("New Tab") { window?.activePane.newTab() }
                .keyboardShortcut("t")
                .disabled(window == nil)
            Button("New Folder") { if let w = window { FileActions.newFolder(in: w.activeTab) } }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(window == nil)
            Button("New Text File") { if let w = window { FileActions.newTextFile(in: w.activeTab) } }
                .disabled(window == nil)
            Divider()
            // Everything the context menus offer is in the menu bar too (Apple's guidelines).
            if let window { FileCommands(window: window) }
            Divider()
            Button("Close Tab") {
                guard let w = window else { return }
                if !w.activePane.closeTab() { NSApp.keyWindow?.performClose(nil) }
            }
            .keyboardShortcut("w")
            Divider()
            Button("Connect to Network Folder…") {
                window?.editingServer = nil
                window?.showConnectSheet = true
            }
            .keyboardShortcut("k")
            .disabled(window == nil)
            Divider()
            // Finder keeps Get Info in the File menu too.
            Button("Get Info") {
                guard let tab = window?.activeTab else { return }
                if !tab.selectedItems.isEmpty { InfoWindows.show(tab.selectedItems) }
                else if tab.url.isFileURL { InfoWindows.show([FileItem(url: tab.url)]) }
            }
            .keyboardShortcut("i")
            .disabled(window == nil)
            Button("Open in Terminal") {
                guard let tab = window?.activeTab else { return }
                // The selected folder if there is exactly one, else the folder shown.
                let selected = tab.selectedItems
                let url = selected.count == 1 && selected[0].isBrowsable ? selected[0].url : tab.url
                if Terminals.canOpen(url) { Terminals.open(url) } else { NSSound.beep() }
            }
            // ⇧⌘T: ⌥⌘T is the system's Show/Hide Toolbar shortcut.
            .keyboardShortcut("t", modifiers: [.command, .shift])
            .disabled(window == nil)
            Button("Find") { window?.activeTab.startSearch() }
                .keyboardShortcut("f")
                .disabled(window == nil)
        }

        CommandGroup(after: .pasteboard) {
            Button("Copy Path") { if let w = window { Clipboard.copyPaths(w.activeTab.selectedURLs.isEmpty ? [w.activeTab.url] : w.activeTab.selectedURLs) } }
                .keyboardShortcut("c", modifiers: [.command, .option])
            Button("Move Here") { if let w = window { Clipboard.paste(into: w.activeTab.url, forceMove: true) } }
                .keyboardShortcut("v", modifiers: [.command, .option])
            Divider()
            // A view of its own, so the items follow the selection (a command group only sees
            // the window model, not changes inside its active tab).
            if let window { SelectionCommands(window: window) }
        }

        CommandMenu("Go") {
            Button("Back") { window?.activeTab.goBack() }.keyboardShortcut("[")
            Button("Forward") { window?.activeTab.goForward() }.keyboardShortcut("]")
            Button("Enclosing Folder") { window?.activeTab.goUp() }.keyboardShortcut(.upArrow)
            Divider()
            Button("Edit Path…") { NotificationCenter.default.post(name: .editPath, object: window?.activeTab) }
                .keyboardShortcut("l")
            Button("Home") { window?.open(FileManager.default.homeDirectoryForCurrentUser) }
                .keyboardShortcut("h", modifiers: [.command, .shift])
            Button("Recents") { window?.open(VirtualLocation.recents.url) }
                .keyboardShortcut("f", modifiers: [.command, .shift])
            Button("Downloads") {
                if let url = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first { window?.open(url) }
            }
            .keyboardShortcut("l", modifiers: [.command, .option])
            Button("Applications") { window?.open(URL(fileURLWithPath: "/Applications")) }
                .keyboardShortcut("a", modifiers: [.command, .shift])
            Divider()
            Button("Add to Favourites") {
                guard let tab = window?.activeTab else { return }
                let folder = tab.selectedItems.first(where: \.isBrowsable)?.url ?? tab.url
                FavoritesStore.shared.add(folder)
            }
            .keyboardShortcut("d")
            Divider()
            Button("Next Tab") { window?.activePane.selectTab(offset: 1) }.keyboardShortcut(.tab, modifiers: .control)
            Button("Previous Tab") { window?.activePane.selectTab(offset: -1) }.keyboardShortcut(.tab, modifiers: [.control, .shift])
        }

        CommandGroup(after: .toolbar) {
            Button("Details") { window?.activeTab.setViewMode(.details) }.keyboardShortcut("1")
            Button("Icons") { window?.activeTab.setViewMode(.icons) }.keyboardShortcut("2")
            Button("Bigger Icons") { if let w = window { Settings.shared.stepIcons(w.activeTab.viewMode, bigger: true) } }
                .keyboardShortcut("+")
            Button("Smaller Icons") { if let w = window { Settings.shared.stepIcons(w.activeTab.viewMode, bigger: false) } }
                .keyboardShortcut("-")
            Divider()
            // Toggles with a checkmark, so the menu says which is on.
            if let window { PaneToggles(window: window) }
            Button(Settings.shared.showHidden ? "Hide Hidden Files" : "Show Hidden Files") { Settings.shared.showHidden.toggle() }
                .keyboardShortcut(".", modifiers: [.command, .shift])
            Button("Reload") { window?.activeTab.reload() }.keyboardShortcut("r")
            ColumnsMenu(pane: window?.activePaneIndex ?? 0)
            Menu("Sort By") {
                ForEach(SortKey.folderKeys) { key in
                    Button(key.title) { window?.activeTab.sortOrder.key = key }
                }
                Divider()
                Button("Ascending") { window?.activeTab.sortOrder.ascending = true }
                Button("Descending") { window?.activeTab.sortOrder.ascending = false }
            }
        }
    }
}

/// Hover texts for the toolbar buttons. SwiftUI's .help does not reach the toolbar's
/// glass container on macOS 26 and later, so the same texts are also set on the
/// NSToolbarItems themselves, which AppKit shows reliably.
@MainActor
/// Hover texts for the header buttons. A toggle says what a click will do now.
enum Tips {
    static var newFolder: String { String(localized: "New folder in this folder (⇧⌘N)") }
    static var newTextFile: String { String(localized: "New empty text file in this folder") }
    static var search: String { String(localized: "Search this folder and its subfolders by name (⌘F)") }
    static var searchNotHere: String { String(localized: "Search works in folders on this Mac and on mounted shares") }
    static var reload: String { String(localized: "Reload this folder (⌘R)") }
    static var share: String { String(localized: "Share the selected files: AirDrop, Messages, Mail…") }
    static var shareNothing: String { String(localized: "Share: select files first") }
    static var twoPanes: String { String(localized: "Two panes side by side, for copying between folders (⌥⌘2)") }
    static var onePane: String { String(localized: "Back to one pane (⌥⌘2)") }
    static var previewOn: String { String(localized: "Show the preview pane for the selected file (⌥⌘P)") }
    static var previewOff: String { String(localized: "Hide the preview pane (⌥⌘P)") }
    static var hiddenOn: String { String(localized: "Show hidden files (⇧⌘.)") }
    static var hiddenOff: String { String(localized: "Hide hidden files (⇧⌘.)") }
    static var connect: String { String(localized: "Connect to a server: SMB, NFS, WebDAV (⌘K)") }
    static var menu: String { String(localized: "Sort, view, new tab and actions for the active pane") }
    static var newTab: String { String(localized: "New tab (⌘T)") }
}

/// The header's Share button. Its own view so it follows the active tab's selection.
struct ShareButton: View {
    @ObservedObject var tab: TabModel

    var body: some View {
        ShareLink(items: tab.selectedURLs) { HeaderSymbol("square.and.arrow.up", label: String(localized: "Share")) }
            .buttonStyle(HeaderIconButtonStyle())
            .help(tab.selectedURLs.isEmpty ? Tips.shareNothing : Tips.share)
            .disabled(tab.selectedURLs.isEmpty)
    }
}

enum BambooHeader {
    /// The header's margins inside the area right of the sidebar (left and right together).
    static let reserved: CGFloat = 24
    /// Room taken in the header row by the window buttons and the sidebar button when the
    /// sidebar is hidden; without it the header does not fit and moves into the » menu.
    static let sidebarHiddenInset: CGFloat = 150
}

/// Which details-view columns the active pane shows; the same choice as a right-click on the column headers.
struct ColumnsMenu: View {
    /// 0: the left (or only) pane, 1: the right pane.
    var pane = 0
    @ObservedObject private var settings = Settings.shared

    var body: some View {
        Menu("Columns") {
            ForEach(Settings.optionalColumns) { key in
                Toggle(key.title, isOn: Binding(get: { settings.columns(pane: pane).contains(key.rawValue) },
                                                set: { _ in settings.toggleColumn(key, pane: pane) }))
            }
        }
    }
}

/// View menu: Two Panes and Preview Pane as checkmark items.
private struct PaneToggles: View {
    @ObservedObject var window: WindowModel
    @AppStorage("showPreview") private var showPreview = false

    var body: some View {
        Toggle("Two Panes", isOn: $window.dualPane).keyboardShortcut("2", modifiers: [.command, .option])
        Button("Switch Pane") { window.switchPane() }
            .keyboardShortcut("`", modifiers: .control)
            .disabled(!window.dualPane)
        Toggle("Preview Pane", isOn: $showPreview).keyboardShortcut("p", modifiers: [.command, .option])
    }
}

/// File menu: the commands for the selected items that used to live only in context menus.
private struct FileCommands: View {
    @ObservedObject var window: WindowModel

    var body: some View { TabFileCommands(window: window, tab: window.activeTab) }

    private struct TabFileCommands: View {
        let window: WindowModel
        @ObservedObject var tab: TabModel

        var body: some View {
            Button("Open") { tab.openSelection() }
                .keyboardShortcut("o")
                .disabled(tab.selection.isEmpty)
            Button("Open in New Tab") {
                for item in tab.selectedItems where item.isBrowsable { window.activePane.newTab(item.url) }
            }
            .disabled(!tab.selectedItems.contains(where: \.isBrowsable))
            Button("Quick Look") {
                if tab.url.isRemote { RemoteFiles.quickLook(tab.selectedItems) } else { QuickLook.shared.toggle(tab.selectedURLs) }
            }
            .keyboardShortcut("y")
            .disabled(tab.selection.isEmpty)
        }
    }
}

private struct SelectionCommands: View {
    @ObservedObject var window: WindowModel

    var body: some View { TabCommands(window: window, tab: window.activeTab) }

    private struct TabCommands: View {
        let window: WindowModel
        @ObservedObject var tab: TabModel

        var body: some View {
            Button("Move to Trash") {
                // The menu sees ⌘⌫ before a text field does. While a name, path or search is being
                // typed it means "delete to the start of the line", never "trash the selection".
                if let editor = NSApp.keyWindow?.firstResponder as? NSTextView {
                    editor.deleteToBeginningOfLine(nil)
                    return
                }
                FileQueue.trash(tab.selectedURLs)
            }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(tab.selection.isEmpty)
            Button("Rename") { if let url = tab.selectedURLs.first { tab.renameRequest = url } }
                .keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF2FunctionKey)!)), modifiers: [])
                .disabled(tab.selection.count != 1)
            Button("Duplicate") { FileQueue.duplicate(tab.selectedURLs) }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(tab.selection.isEmpty)
            Button("Compress") { FileQueue.shared.compress(tab.selectedURLs, in: tab.url) }
                .disabled(tab.selection.isEmpty || !tab.url.isFileURL)
            Button("Compress…") { FileQueue.shared.compressWithOptions(tab.selectedURLs, in: tab.url) }
                .disabled(tab.selection.isEmpty || !tab.url.isFileURL)
            Button("Extract Here") { FileQueue.shared.extract(tab.selectedURLs) }
                .disabled(!tab.selectedURLs.contains(where: ArchiveFormat.isArchive))
            Divider()
            Button("Copy to Other Pane") { if let o = window.otherTab { FileQueue.shared.copy(tab.selectedURLs, to: o.url) } }
                .keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF5FunctionKey)!)), modifiers: [])
                .disabled(tab.selection.isEmpty || window.otherTab == nil)
            Button("Move to Other Pane") { if let o = window.otherTab { FileQueue.shared.move(tab.selectedURLs, to: o.url) } }
                .keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF6FunctionKey)!)), modifiers: [])
                .disabled(tab.selection.isEmpty || window.otherTab == nil)
        }
    }
}
