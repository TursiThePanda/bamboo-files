import AppKit
import SwiftUI

@main
struct BambooApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup("Bamboo", id: "browser") {
            MainView()
        }
        .defaultSize(width: 1100, height: 700)
        .commands { BambooCommands() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            _ = VolumesStore.shared
            MountKeeper.shared.start()
        }
    }
}

struct MainView: View {
    @StateObject private var window = WindowModel()
    @ObservedObject private var settings = Settings.shared
    @ObservedObject private var iconTint = IconTint.shared
    @State private var connectAddress: String?
    @State private var showPreview = false
    /// Width of the area right of the sidebar; the header's address bar is sized from it.
    @State private var detailWidth: CGFloat = 900
    @SceneStorage("dualPane") private var storedDualPane = false

    var body: some View {
        NavigationSplitView {
            Sidebar(window: window)
                .navigationSplitViewColumnWidth(min: 170, ideal: 210, max: 320)
        } detail: {
            VStack(spacing: 0) {
                HSplitView {
                    ForEach(Array(window.panes.prefix(window.dualPane ? 2 : 1).enumerated()), id: \.element.id) { index, pane in
                        PaneView(pane: pane, window: window, isActive: !window.dualPane || index == window.activePaneIndex)
                            .frame(minWidth: 320)
                    }
                    if showPreview {
                        PreviewPane(tab: window.activeTab)
                    }
                }
                OperationsBar()
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { detailWidth = $0 }
        }
        .background(WindowTitle(tab: window.activeTab))
        .background(WindowAccessor { w in
            NavigationGestures.register(w, model: window)
            ToolbarTips.apply(to: w)
        })
        // With one pane the address bar is in the header, so the title would only repeat it.
        .toolbar(removing: window.dualPane ? nil : .title)
        .toolbar {
            if !window.dualPane {
                // One pane: the whole header row is Bamboo's own, so every gap and margin is
                // fixed and only the address bar changes with the window width. (System toolbar
                // groups keep their own spacing and would not line up with it.)
                ToolbarItem(placement: .navigation) {
                    let pane = window.activePane
                    HeaderBar(tab: window.activeTab,
                              newTab: pane.tabs.count > 1 ? nil : { pane.newTab(); window.focus(pane) }) {
                        actionButtons(header: true)
                    }
                    .frame(width: max(560, detailWidth - BambooHeader.reserved))
                }
                .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItemGroup { actionButtons(header: false) }
            }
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
        .onAppear { window.dualPane = storedDualPane }
        .onChange(of: window.dualPane) { _, now in storedDualPane = now }
        .focusedSceneValue(\.windowModel, window)
        // Controls take the folder colour too, so the whole app matches the folders.
        .tint(Color(nsColor: iconTint.color))
    }
}

/// Keeps the window title on the active tab's folder.

extension MainView {
    /// New folder, share, two panes, preview, hidden files, connect. In the one-pane header
    /// they use Bamboo's icon slots; in the two-pane toolbar the system's own buttons.
    @ViewBuilder
    func actionButtons(header: Bool) -> some View {
        let tab = window.activeTab
        if header {
            HStack(spacing: 0) {
                Button { FileActions.newFolder(in: tab) } label: { HeaderSymbol("folder.badge.plus", label: "New Folder") }
                    .buttonStyle(HeaderIconButtonStyle())
                    .disabled(tab.isVirtual)
                    .help(ToolbarTips.text["New Folder"]!)
                ShareButton(tab: tab, header: true)
                Button { window.dualPane.toggle() } label: { HeaderSymbol("rectangle.split.2x1", label: "Two Panes") }
                    .buttonStyle(HeaderIconButtonStyle(selected: window.dualPane))
                    .help(ToolbarTips.text["Two Panes"]!)
                Button { showPreview.toggle() } label: { HeaderSymbol("sidebar.right", label: "Preview") }
                    .buttonStyle(HeaderIconButtonStyle(selected: showPreview))
                    .help(ToolbarTips.text["Preview"]!)
                Button { settings.showHidden.toggle() } label: { HeaderSymbol("eye", label: "Hidden Files") }
                    .buttonStyle(HeaderIconButtonStyle(selected: settings.showHidden))
                    .help(ToolbarTips.text["Hidden Files"]!)
                Button { window.editingServer = nil; connectAddress = nil; window.showConnectSheet = true } label: {
                    HeaderSymbol("network", label: "Connect")
                }
                .buttonStyle(HeaderIconButtonStyle())
                .help(ToolbarTips.text["Connect"]!)
            }
        } else {
            Button { FileActions.newFolder(in: tab) } label: { Label("New Folder", systemImage: "folder.badge.plus") }
                .help(ToolbarTips.text["New Folder"]!)
                .disabled(tab.isVirtual)
            ShareButton(tab: tab)
            Toggle(isOn: $window.dualPane) { Label("Two Panes", systemImage: "rectangle.split.2x1") }
                .help(ToolbarTips.text["Two Panes"]!)
            Toggle(isOn: $showPreview) { Label("Preview", systemImage: "sidebar.right") }
                .help(ToolbarTips.text["Preview"]!)
            Toggle(isOn: $settings.showHidden) { Label("Hidden Files", systemImage: "eye") }
                .help(ToolbarTips.text["Hidden Files"]!)
            Button { window.editingServer = nil; connectAddress = nil; window.showConnectSheet = true } label: {
                Label("Connect", systemImage: "network")
            }
            .help(ToolbarTips.text["Connect"]!)
        }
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
                Button {
                    job.pauseRequested.toggle()
                    job.state = job.pauseRequested ? .paused : .running
                } label: { Image(systemName: job.state == .paused ? "play.fill" : "pause.fill") }
                    .help(job.state == .paused ? "Resume" : "Pause")
                Button { job.cancelRequested = true; job.pauseRequested = false } label: { Image(systemName: "xmark.circle.fill") }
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
            parts.append("\(Format.size.string(fromByteCount: job.doneBytes)) of \(Format.size.string(fromByteCount: job.totalBytes))")
        }
        if job.bytesPerSecond > 0 { parts.append("\(Format.size.string(fromByteCount: Int64(job.bytesPerSecond)))/s") }
        if job.bytesPerSecond > 0, job.totalBytes > job.doneBytes {
            let seconds = Double(job.totalBytes - job.doneBytes) / job.bytesPerSecond
            parts.append("about \(Self.duration.string(from: seconds) ?? "") left")
        }
        if job.state == .paused { parts.append("paused") }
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
        }

        CommandGroup(after: .pasteboard) {
            Button("Copy Path") { if let w = window { Clipboard.copyPaths(w.activeTab.selectedURLs.isEmpty ? [w.activeTab.url] : w.activeTab.selectedURLs) } }
                .keyboardShortcut("c", modifiers: [.command, .option])
            Button("Move Here") { if let w = window { Clipboard.paste(into: w.activeTab.url, forceMove: true) } }
                .keyboardShortcut("v", modifiers: [.command, .option])
            Divider()
            Button("Move to Trash") { if let w = window { FileQueue.trash(w.activeTab.selectedURLs) } }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(window?.activeTab.selection.isEmpty ?? true)
            Button("Rename") { if let w = window, let url = w.activeTab.selectedURLs.first { w.activeTab.renameRequest = url } }
                .disabled(window?.activeTab.selection.count != 1)
            Button("Duplicate") { if let w = window { FileQueue.duplicate(w.activeTab.selectedURLs) } }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            Button("Compress to ZIP") { if let w = window { FileQueue.shared.compress(w.activeTab.selectedURLs, in: w.activeTab.url) } }
                .disabled(window?.activeTab.selection.isEmpty ?? true)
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
            Divider()
            Button("Two Panes") { window?.dualPane.toggle() }.keyboardShortcut("2", modifiers: [.command, .option])
            Button("Switch Pane") { window?.switchPane() }.keyboardShortcut("`", modifiers: .control)
            Button("Preview Pane") { NotificationCenter.default.post(name: .togglePreview, object: nil) }
                .keyboardShortcut("p", modifiers: [.command, .option])
            Button(Settings.shared.showHidden ? "Hide Hidden Files" : "Show Hidden Files") { Settings.shared.showHidden.toggle() }
                .keyboardShortcut(".", modifiers: [.command, .shift])
            Button("Reload") { window?.activeTab.reload() }.keyboardShortcut("r")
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
enum ToolbarTips {
    static let text: [String: String] = [
        "New Folder": "New folder in the current folder (⇧⌘N)",
        "Share": "Share the selected files: AirDrop, Messages, Mail…",
        "Two Panes": "Two panes side by side, for copying between folders (⌥⌘2)",
        "Preview": "Preview pane: shows the selected file on the right (⌥⌘P)",
        "Hidden Files": "Show hidden files (⇧⌘.)",
        "Connect": "Connect to a server: SMB, NFS, WebDAV… (⌘K)",
    ]

    static func apply(to window: NSWindow) {
        guard let items = window.toolbar?.items else { return }
        for item in items {
            if let tip = text[item.label] ?? text[item.paletteLabel], item.toolTip != tip {
                item.toolTip = tip
            }
        }
    }
}

/// The toolbar's Share button. Its own view so it follows the active tab's selection.
struct ShareButton: View {
    @ObservedObject var tab: TabModel
    var header = false

    var body: some View {
        if header {
            ShareLink(items: tab.selectedURLs) { HeaderSymbol("square.and.arrow.up", label: "Share") }
                .buttonStyle(HeaderIconButtonStyle())
                .help(ToolbarTips.text["Share"]!)
                .disabled(tab.selectedURLs.isEmpty)
        } else {
            ShareLink(items: tab.selectedURLs) { Label("Share", systemImage: "square.and.arrow.up") }
                .help(ToolbarTips.text["Share"]!)
                .disabled(tab.selectedURLs.isEmpty)
        }
    }
}

enum BambooHeader {
    /// The header's margins inside the area right of the sidebar (left and right together).
    static let reserved: CGFloat = 24
}
