import AppKit
import SwiftUI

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
    @Environment(\.openWindow) private var openWindow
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
                // One container for all the header's glass capsules: SwiftUI draws them in one
                // pass. Each capsule drawing its own glass made the header flicker while the
                // window was resized.
                GlassEffectContainer(spacing: HeaderBar<EmptyView>.gap) {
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
                                  newTab: pane.tabs.count > 1 ? nil : { pane.newTab(); window.focus(pane) },
                                  buttonCount: settings.headerButtons.count, width: headerWidth) { shown in
                            actionButtons(shown: shown)
                        }
                    }
                }
                }
                .frame(width: headerWidth, alignment: .leading)
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .sheet(isPresented: $window.showConnectSheet) {
            ConnectSheet(window: window, address: connectAddress)
        }
        .sheet(item: $window.batchRename) { request in
            BatchRenameSheet(request: request) { window.batchRename = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: .connectAddress)) { note in
            guard let address = note.object as? String else { return }
            window.editingServer = nil
            connectAddress = address
            window.showConnectSheet = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .togglePreview)) { _ in showPreview.toggle() }
        .onReceive(NotificationCenter.default.publisher(for: .externalOpen)) { _ in takeExternalOpens() }
        .onDisappear {
            ExternalOpen.shared.openWindows -= 1
            WindowRestore.unregister(window)
        }
        .onAppear {
            ExternalOpen.shared.openWindows += 1
            window.dualPane = storedDualPane
            // Windows open at launch come back with the folders and tabs they had at the last quit.
            if WindowRestore.register(window) { openWindow(id: "browser") }
            takeExternalOpens()
            // `open "Bamboo Files.app" --args -open sftp://host/~` (or a path) opens it in the first window.
            // Only from this launch's arguments: a value stored with `defaults write` would open
            // the same address at every launch.
            let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
            if let address = arguments["open"] as? String, !MainView.openedLaunchAddress {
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
    /// with everything in a capsule of its own (David 2026-12-05). Only the first `shown` buttons
    /// are drawn: the header drops the rest when the window is narrow.
    /// The header row's width: the area right of the sidebar, less the header's margins. No
    /// larger floor than the narrowest window needs: a header wider than the toolbar's room is
    /// moved whole into the toolbar's » menu (it was 560, wider than a minimum-size window).
    /// The header drops buttons instead, down to arrows, path and ≡.
    var headerWidth: CGFloat {
        max(300, detailWidth - BambooHeader.reserved
            - (sidebarVisibility == .detailOnly ? BambooHeader.sidebarHiddenInset : 0))
    }

    @ViewBuilder
    func actionButtons(shown: Int) -> some View {
        HStack(spacing: HeaderBar<EmptyView>.gap) {
            if shown > 0 {
                HStack(spacing: 0) {
                    ForEach(settings.headerButtons.prefix(shown)) { button in headerButton(button) }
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

private struct WindowTitle: View {
    @ObservedObject var tab: TabModel
    var body: some View { Color.clear.navigationTitle(tab.title).navigationSubtitle(tab.url.displayPath) }
}

