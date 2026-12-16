import AppKit
import SwiftUI

struct MainView: View {
    @MainActor static var openedLaunchAddress = false

    /// Folders and reveals from other apps: each opens in a new tab of this window.
    private func takeExternalOpens() {
        // Every window hears about a request and the one in front takes it. (The first to ask
        // took it before: the oldest window, also when it was behind the others or in the Dock.)
        let nsWindow = ToolbarRelayout.window(for: window)
        if let front = Self.frontBrowserWindow, front !== nsWindow { return }
        let requests = ExternalOpen.shared.take()
        guard !requests.isEmpty else { return }
        if let nsWindow {
            if nsWindow.isMiniaturized { nsWindow.deminiaturize(nil) }
            nsWindow.makeKeyAndOrderFront(nil)
        }
        for request in requests {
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

    /// The browser window a folder from another app opens in: the key or main one, else the
    /// frontmost. Nil when no browser window is on screen or in the Dock yet (the first window
    /// at launch takes the request then).
    private static var frontBrowserWindow: NSWindow? {
        let usable: (NSWindow) -> Bool = { NavigationGestures.isBrowser($0) && ($0.isVisible || $0.isMiniaturized) }
        return [NSApp.keyWindow, NSApp.mainWindow].compactMap { $0 }.first(where: usable)
            ?? NSApp.orderedWindows.first(where: usable)
    }

    /// One pane's minimum width, and two panes' with their divider.
    private var panesMinWidth: CGFloat { window.dualPane ? 641 : 320 }
    /// The sidebar's minimum width (its column width below).
    private static let sidebarMinWidth: CGFloat = 170
    /// The sidebar's width as it is drawn. The window's minimum counts with this, not with the
    /// column's own minimum: the split view does not narrow a sidebar the user made wider when
    /// the window shrinks, it pushed the content out of the window instead and the header went
    /// into the » menu.
    @State private var sidebarWidth: CGFloat = 0
    /// The lowest the area under the header gets: tab strip, a few rows and the status line.
    private static let detailMinHeight: CGFloat = 300

    /// The narrowest the area right of the sidebar gets: the panes (and the preview pane) at
    /// their minimum, and never less than the header needs to stay out of the toolbar's » menu.
    /// With the sidebar hidden the header shares its row with the window buttons, so it needs
    /// that much more.
    private var detailMinWidth: CGFloat {
        let panes = panesMinWidth + (showPreview ? PreviewPane.minWidth + 1 : 0)
        let header = BambooHeader.minWidth + BambooHeader.reserved
            + (sidebarVisibility == .detailOnly ? BambooHeader.sidebarHiddenInset : 0)
        return max(panes, header)
    }

    @StateObject private var window = WindowModel()
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var settings = Settings.shared
    @ObservedObject private var iconTint = IconTint.shared
    @State private var connectAddress: String?
    @AppStorage("showPreview") private var showPreview = false
    /// The preview pane's width, kept between launches.
    @AppStorage("previewWidth") private var previewWidth: Double = 320
    /// The width of the area right of the sidebar, from which the header's width is worked out.
    /// Not @State: the width changes on every step of a window animation, and a @State here
    /// rebuilt the whole window (split view, toolbar and all) each time. Only HeaderSlot reads it.
    @StateObject private var headerGeometry = HeaderGeometry()
    /// With the sidebar hidden, the window buttons and the sidebar button share the header row.
    @State private var sidebarVisibility: NavigationSplitViewVisibility = .all
    /// Where the divider between two panes is, in window coordinates; the header lines up with it.
    @State private var dividerX: CGFloat = 0
    // Kept between launches (SceneStorage is only restored with macOS window restoration).
    @AppStorage("dualPane") private var storedDualPane = false

    /// The browser, the preview pane and the operations bar under the header.
    private var detail: some View {
        VStack(spacing: 0) {
            // One line under the whole header, over the browser and the preview pane alike, as
            // in Finder (David, 2026-12-06).
            Divider()
            PreviewSplit(showPreview: showPreview, width: $previewWidth,
                         mainMinWidth: panesMinWidth) {
                PaneSplit(window: window) { dividerX = $0 }
            } preview: {
                PreviewPane(tab: window.activeTab)
            }
            OperationsBar()
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: {
            let benchStart = CFAbsoluteTimeGetCurrent()
            defer { Bench.count("MainView.geometry", since: benchStart) }
            let geometry = headerGeometry
            let step = geometry.detailWidth - $0
            geometry.detailWidth = $0
            // The header gets this width one step after the window, so while the window
            // shrinks (an unzoom animation) it is a step too wide, AppKit moves it into the
            // » menu, and it flickered in and out (David, 2026-12-06). Leave a step and a
            // half of room while the window shrinks; once the size stays put the lead goes.
            // Only the window shrinking counts: showing the sidebar or the preview narrows
            // the detail area in one go, and a lead there folded the header for a moment.
            let nsWindow = ToolbarRelayout.window(for: window)
            let width = nsWindow?.frame.width ?? 0
            let windowShrank = width < geometry.windowWidth
            geometry.windowWidth = width
            geometry.shrinkLead = step > 0 && windowShrank ? min(step * 1.5, 400) : 0
            if geometry.shrinkLead > 0 {
                // A live resize waits for the mouse; an animation (unzoom, tiling) sends its
                // next step within a frame or two, so a step with none after it (a window
                // made smaller in one go) loses the lead almost at once.
                let live = nsWindow?.inLiveResize ?? false
                let settled = $0
                DispatchQueue.main.asyncAfter(deadline: .now() + (live ? 0.15 : 0.04)) {
                    if geometry.detailWidth == settled { geometry.shrinkLead = 0 }
                }
            }
            // The header item takes its new width a moment after the window's; AppKit lays
            // the toolbar out with the old one first. When that was too wide (the window got
            // smaller), the header went into the » menu and stayed there, or flickered in and
            // out during an unzoom (David, 2026-12-06). Lay the toolbar out again once the
            // header has its new width.
            DispatchQueue.main.async { ToolbarRelayout.run(for: window) }
        }
    }

    var body: some View {
        let benchStart = CFAbsoluteTimeGetCurrent()
        let content = bodyContent
        Bench.count("MainView.body", since: benchStart)
        return content
    }

    @ViewBuilder private var bodyContent: some View {
        NavigationSplitView(columnVisibility: $sidebarVisibility) {
            Sidebar(window: window)
                .navigationSplitViewColumnWidth(min: Self.sidebarMinWidth, ideal: 210, max: 320)
                .background(GeometryReader { geo in
                    Color.clear.onChange(of: geo.size.width, initial: true) { _, width in sidebarWidth = width }
                })
        } detail: {
            // macOS 27 lights the toolbar's background while the pointer is over the header, one
            // piece per scroll view under it ("pocket"). With the preview pane that made two
            // pieces that lit up separately; Finder has one (David, 2026-12-06). So the whole
            // detail area sits in one scroll view that never scrolls; the lists keep their own.
            GeometryReader { geo in
                ScrollView {
                    detail.frame(width: geo.size.width, height: geo.size.height)
                }
                .scrollDisabled(true)
                .scrollIndicators(.never)
            }
            // A GeometryReader and a ScrollView take any size, so the minimum of what is inside
            // no longer reached the window: it could be shrunk until the panes were cut off and
            // the header went into the » menu (David, 2026-12-06). The minimum is stated here.
            .frame(minWidth: detailMinWidth, minHeight: Self.detailMinHeight)
        }
        .background(WindowTitle(tab: window.activeTab))
        .background(WindowAccessor { w in
            NavigationGestures.register(w, model: window)
            // The same minimum on the window itself, so a drag and macOS's tiling both stop at
            // it, and a window narrower than a new minimum (second pane, preview or sidebar
            // turned on) is widened.
            WindowMinimum.apply(to: w,
                                width: (sidebarVisibility == .detailOnly ? 0 : max(Self.sidebarMinWidth, ceil(sidebarWidth))) + detailMinWidth,
                                height: Self.detailMinHeight)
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
                HeaderSlot(geometry: headerGeometry, sidebarHidden: sidebarVisibility == .detailOnly) { headerWidth in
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
                }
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
                    let url = URL(fileURLWithPath: (address as NSString).expandingTildeInPath)
                    // A file is shown in its folder and selected, not opened as a folder.
                    if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == false {
                        let folder = url.deletingLastPathComponent()
                        window.open(folder)
                        window.activeTab.selection = [url.normalized]
                    } else {
                        window.open(url)
                    }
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

extension MainView {
    /// The one-pane header's buttons: the ones chosen in Settings in one capsule, then the ≡ menu
    /// with everything in a capsule of its own (David 2026-12-05). Only the first `shown` buttons
    /// are drawn: the header drops the rest when the window is narrow.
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

    /// Every button names itself for VoiceOver on the button, not only on the symbol inside it:
    /// once at launch all of them were announced with the header toolbar item's own label
    /// ("Back", from its first button).
    @ViewBuilder
    func headerButton(_ button: HeaderButton) -> some View {
        let tab = window.activeTab
        switch button {
        case .search:
            Button { tab.searchText == nil ? tab.startSearch() : tab.endSearch() } label: { HeaderSymbol(button.symbol, label: button.title) }
                .accessibilityLabel(button.title)
                .buttonStyle(HeaderIconButtonStyle(selected: tab.searchText != nil))
                .disabled(!tab.canSearch)
                .help(tab.canSearch ? Tips.search : Tips.searchNotHere)
        case .newFolder:
            Button { FileActions.newFolder(in: tab) } label: { HeaderSymbol(button.symbol, label: button.title) }
                .accessibilityLabel(button.title)
                .buttonStyle(HeaderIconButtonStyle())
                .disabled(tab.isVirtual)
                .help(Tips.newFolder)
        case .newTextFile:
            Button { FileActions.newTextFile(in: tab) } label: { HeaderSymbol(button.symbol, label: button.title) }
                .accessibilityLabel(button.title)
                .buttonStyle(HeaderIconButtonStyle())
                .disabled(tab.isVirtual)
                .help(Tips.newTextFile)
        case .share:
            ShareButton(tab: tab)
        case .twoPanes:
            twoPanesButton
        case .preview:
            Button { showPreview.toggle() } label: { HeaderSymbol(button.symbol, label: button.title) }
                .accessibilityLabel(button.title)
                .buttonStyle(HeaderIconButtonStyle(selected: showPreview))
                .help(showPreview ? Tips.previewOff : Tips.previewOn)
        case .hiddenFiles:
            Button { settings.showHidden.toggle() } label: { HeaderSymbol(button.symbol, label: button.title) }
                .accessibilityLabel(button.title)
                .buttonStyle(HeaderIconButtonStyle(selected: settings.showHidden))
                .help(settings.showHidden ? Tips.hiddenOff : Tips.hiddenOn)
        case .reload:
            Button { tab.reload() } label: { HeaderSymbol(button.symbol, label: button.title) }
                .accessibilityLabel(button.title)
                .buttonStyle(HeaderIconButtonStyle())
                .help(Tips.reload)
        case .connect:
            Button(action: openConnect) { HeaderSymbol(button.symbol, label: String(localized: "Connect")) }
                .accessibilityLabel(String(localized: "Connect"))
                .buttonStyle(HeaderIconButtonStyle())
                .help(Tips.connect)
        }
    }

    var twoPanesButton: some View {
        Button { window.dualPane.toggle() } label: { HeaderSymbol("rectangle.split.2x1", label: String(localized: "Two Panes")) }
            .accessibilityLabel(String(localized: "Two Panes"))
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
    var body: some View {
        Color.clear.navigationTitle(tab.title).navigationSubtitle(tab.url.displayPath)
            .focusedSceneValue(\.menuState, MenuState(tab))
    }
}


/// Lays the toolbar of a browser window out again (see MainView's detail width).
@MainActor enum ToolbarRelayout {
    static func window(for model: WindowModel) -> NSWindow? {
        NSApp.windows.first { NavigationGestures.windowModel(for: $0) === model }
    }

    static func run(for model: WindowModel) {
        let benchStart = CFAbsoluteTimeGetCurrent()
        defer { Bench.count("ToolbarRelayout.run", since: benchStart) }
        guard let window = window(for: model), let toolbar = window.toolbar else { return }
        // SwiftUI gives the header's toolbar item the first button's tooltip ("Back"), so every
        // empty spot of the header showed "Back" (David, 2026-12-06). The buttons keep their own.
        // SwiftUI sets it again whenever it updates the toolbar, so it is cleared on every change.
        for item in toolbar.items where isHeader(item) { clearTooltip(item) }
        guard
              // Only when the header (Bamboo's one item; the others are AppKit's and SwiftUI's)
              // was pushed into the » menu: a relayout on every step of a live resize made the
              // header flicker.
              let header = toolbar.items.first(where: isHeader),
              toolbar.visibleItems?.contains(header) == false,
              let frame = window.contentView?.superview else { return }
        guard let bar = find(in: frame) else {
            // The toolbar view is found by a private class name. If a macOS update renames it,
            // the header would stay in the » menu with no sign of why: say so once.
            if !reportedMissingBar {
                reportedMissingBar = true
                NSLog("Bamboo: the toolbar view was not found, the header cannot be laid out again")
            }
            return
        }
        // In the » menu the item's view keeps the frame of the wider header it had when it was
        // moved there, and AppKit measures it by that frame: the header stayed in the menu until
        // the window was wide enough for the old width. Give the view its present size first.
        if let view = header.view {
            view.invalidateIntrinsicContentSize()
            view.needsLayout = true
            view.layoutSubtreeIfNeeded()
        }
        func mark(_ view: NSView) { view.needsLayout = true; view.subviews.forEach(mark) }
        mark(bar)
        bar.layoutSubtreeIfNeeded()
    }

    private static var reportedMissingBar = false
    private static var tooltipWatchKey: UInt8 = 0

    private static func clearTooltip(_ item: NSToolbarItem) {
        if item.toolTip != nil { item.toolTip = nil }
        // The item viewer shows its own copy of the tooltip.
        if let viewer = item.view?.superview, viewer.toolTip != nil { viewer.toolTip = nil }
        // The watch is kept on the item itself and goes with it. (A table keyed by the item's
        // address was never emptied, and a later window's item at a reused address got no watch.)
        guard objc_getAssociatedObject(item, &tooltipWatchKey) == nil else { return }
        let watch = item.observe(\.toolTip, options: [.new]) { item, _ in
            // After the change, not inside it (setting it inside its own observation loops).
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if item.toolTip != nil { item.toolTip = nil }
                    if let viewer = item.view?.superview, viewer.toolTip != nil { viewer.toolTip = nil }
                }
            }
        }
        objc_setAssociatedObject(item, &tooltipWatchKey, watch, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    /// Bamboo's header item; the others are AppKit's and SwiftUI's (sidebar button, spaces).
    private static func isHeader(_ item: NSToolbarItem) -> Bool {
        let id = item.itemIdentifier.rawValue
        return !id.hasPrefix("com.apple.") && !id.hasPrefix("NSToolbar")
    }

    /// AppKit's toolbar view in the window's title bar (a private class, found by name).
    private static func find(in view: NSView) -> NSView? {
        if String(describing: type(of: view)).hasPrefix("NSToolbarView") { return view }
        for sub in view.subviews { if let found = find(in: sub) { return found } }
        return nil
    }
}

/// The browser window's hard minimum size. SwiftUI passes the content's minimum on to the window
/// (MainView's frame), and the same size is set here on the window and as constraints on its
/// content view, which a mouse resize, macOS's tiling and Move & Resize all respect.
@MainActor enum WindowMinimum {
    private static var constraintsKey: UInt8 = 0

    /// `width` and `height` are for the area under the toolbar (sidebar included).
    static func apply(to window: NSWindow, width: CGFloat, height: CGFloat) {
        let benchStart = CFAbsoluteTimeGetCurrent()
        defer { Bench.count("WindowMinimum.apply", since: benchStart) }
        guard let content = window.contentView else { return }
        // The content view reaches up under the toolbar; the minimum height is for what is below it.
        let chrome = max(0, content.frame.height - window.contentLayoutRect.height)
        let size = NSSize(width: width, height: height + chrome)
        // A window smaller than a minimum that just grew gets wider, kept on its screen.
        let grow = NSSize(width: max(0, size.width - content.frame.width), height: max(0, size.height - content.frame.height))
        if grow.width > 0 || grow.height > 0, !window.styleMask.contains(.fullScreen) {
            var frame = window.frame
            frame.size.width += grow.width
            frame.size.height += grow.height
            frame.origin.y -= grow.height
            if let screen = window.screen?.visibleFrame {
                if frame.maxX > screen.maxX { frame.origin.x = max(screen.minX, screen.maxX - frame.width) }
                if frame.minY < screen.minY { frame.origin.y = screen.minY }
            }
            window.setFrame(frame, display: true)
        }
        if window.contentMinSize != size { window.contentMinSize = size }
        if let saved = objc_getAssociatedObject(window, &constraintsKey) as? [NSLayoutConstraint], saved.count == 2 {
            if saved[0].constant != size.width { saved[0].constant = size.width }
            if saved[1].constant != size.height { saved[1].constant = size.height }
        } else {
            let made = [content.widthAnchor.constraint(greaterThanOrEqualToConstant: size.width),
                        content.heightAnchor.constraint(greaterThanOrEqualToConstant: size.height)]
            NSLayoutConstraint.activate(made)
            objc_setAssociatedObject(window, &constraintsKey, made, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
    }
}

/// The area right of the sidebar as it was at the last step of a window resize or animation.
@MainActor final class HeaderGeometry: ObservableObject {
    @Published var detailWidth: CGFloat = 900
    /// While the window shrinks: room kept free for the next step (see HeaderSlot).
    @Published var shrinkLead: CGFloat = 0
    /// The window's own width at the last step, to tell a window that shrinks from a detail area
    /// that got narrower inside a window of the same size (sidebar or preview shown).
    var windowWidth: CGFloat = 0
}

/// The header's toolbar item: sized from the detail area, so a step of a window animation
/// updates this view and not the whole window.
struct HeaderSlot<Content: View>: View {
    @ObservedObject var geometry: HeaderGeometry
    let sidebarHidden: Bool
    @ViewBuilder var content: (CGFloat) -> Content

    var body: some View {
        let width = headerWidth
        content(width).frame(width: width, alignment: .leading)
    }

    /// The header row's width: the area right of the sidebar, less the header's margins. No
    /// larger floor than the narrowest window needs: a header wider than the toolbar's room is
    /// moved whole into the toolbar's » menu (it was 560, wider than a minimum-size window).
    /// The header drops buttons instead, down to arrows, path and ≡. The window's minimum
    /// (detailMinWidth) is worked out from the same numbers, so at rest the floor is never the
    /// larger value; it only limits the lead while the window shrinks.
    var headerWidth: CGFloat {
        max(BambooHeader.minWidth, geometry.detailWidth - BambooHeader.reserved - geometry.shrinkLead
            - (sidebarHidden ? BambooHeader.sidebarHiddenInset : 0))
    }
}
