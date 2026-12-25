import AppKit
import SwiftUI

/// The ≡ menu at the end of the header, with one pane and with two: view, sort, columns and
/// everything the header can show as buttons, for the active pane.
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
                    ForEach(ViewMode.allCases) { Text($0.title).tag($0) }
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
                    Divider()
                    Toggle("Keep Folders on Top", isOn: Binding(get: { tab.sortOrder.foldersFirst }, set: { tab.sortOrder.foldersFirst = $0 }))
                }
                ColumnsMenu(pane: window.activePaneIndex)
                Divider()
                // Titles only. macOS drew the symbols of some items (the view picker, Settings…)
                // and not of the others, which looked like a mistake; a menu has icons on every
                // item or on none.
                Button("Search") { tab.startSearch() }
                    .disabled(!tab.canSearch)
                Button("New Tab") { window.activePane.newTab() }
                Button("New Folder") { FileActions.newFolder(in: tab) }
                    .disabled(tab.isVirtual)
                Button("New Text File") { FileActions.newTextFile(in: tab) }
                    .disabled(tab.isVirtual)
                Button("Reload") { tab.reloadByUser() }
                ShareLink(items: tab.selectedURLs) { Text("Share") }
                    .disabled(tab.selectedURLs.isEmpty)
                Divider()
                Toggle("Preview", isOn: $showPreview)
                Toggle("Hidden Files", isOn: $settings.showHidden)
                Toggle("Two Panes", isOn: $window.dualPane)
                Divider()
                Button("Connect to Server…", action: connect)
                SettingsLink { Text("Settings…") }
            } label: {
                // The whole slot opens the menu, not only the small glyph in its middle.
                HeaderSymbol("line.3.horizontal", label: String(localized: "Menu")).headerSlot()
            }
            .menuIndicator(.hidden)
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel(String(localized: "Menu"))
        }
        .help(Tips.menu)
    }

    private var sortKeys: [SortKey] {
        if case .recents = VirtualLocation(tab.url) { return SortKey.allCases }
        return SortKey.folderKeys
    }
}

/// Hover texts for the header buttons. A toggle says what a click will do now.
@MainActor
enum Tips {
    static var newFolder: String { String(localized: "New folder in this folder") }
    static var newTextFile: String { String(localized: "New empty text file in this folder") }
    static var search: String { String(localized: "Search this folder and its subfolders by name") }
    static var searchNotHere: String { String(localized: "Search works in folders on this Mac, on mounted shares and on SFTP, FTP and S3 servers") }
    static var reload: String { String(localized: "Reload this folder") }
    static var share: String { String(localized: "Share the selected files: AirDrop, Messages, Mail…") }
    static var shareNothing: String { String(localized: "Share: select files first") }
    static var twoPanes: String { String(localized: "Two panes side by side, for copying between folders") }
    static var onePane: String { String(localized: "Back to one pane") }
    static var previewOn: String { String(localized: "Show the preview pane for the selected file") }
    static var previewOff: String { String(localized: "Hide the preview pane") }
    static var hiddenOn: String { String(localized: "Show hidden files") }
    static var hiddenOff: String { String(localized: "Hide hidden files") }
    static var connect: String { String(localized: "Connect to a server: SMB, NFS, WebDAV, SFTP, FTP, S3") }
    static var menu: String { String(localized: "Sort, view, new tab and actions for the active pane") }
    static var newTab: String { String(localized: "New tab") }
}

/// The header's Share button. Its own view so it follows the active tab's selection.
struct ShareButton: View {
    @ObservedObject var tab: TabModel

    var body: some View {
        ShareLink(items: tab.selectedURLs) { HeaderSymbol("square.and.arrow.up", label: String(localized: "Share")) }
            .accessibilityLabel(String(localized: "Share"))
            .buttonStyle(HeaderIconButtonStyle())
            .help(tab.selectedURLs.isEmpty ? Tips.shareNothing : Tips.share)
            .disabled(tab.selectedURLs.isEmpty)
    }
}

enum BambooHeader {
    /// The header's margins inside the area right of the sidebar (left and right together).
    static let reserved: CGFloat = 24
    /// The narrowest the header gets: arrows without Forward, a path of about 160 pt and the ≡
    /// menu. MainView's window minimum keeps at least this much room for it.
    static let minWidth: CGFloat = 300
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

/// The window header with two panes: each pane's arrows and path sit above that pane,
/// and one menu at the end holds what the one-pane header shows as buttons.
struct DualHeaderBar<Trailing: View>: View {
    @ObservedObject var window: WindowModel
    /// The panes' divider in window coordinates. The header does not start exactly where the
    /// panes start (it was 4 pt off), so both are measured in the window and compared.
    let dividerX: CGFloat
    @State private var originX: CGFloat = 0
    @ViewBuilder var trailing: () -> Trailing

    private var gap: CGFloat { HeaderBar<EmptyView>.gap }

    var body: some View {
        HStack(spacing: 0) {
            if window.panes.count == 2 {
                PaneAddress(pane: window.panes[0], window: window)
                    .padding(.horizontal, gap)
                    .frame(width: max(dividerX - originX, 0))
                // The panes' divider carried up through the header, so each address bar
                // clearly belongs to the pane below it. Taller than the row (negative padding
                // keeps the row's height), so it reaches the top and bottom of the header.
                Rectangle()
                    .fill(Color(nsColor: .separatorColor))
                    .frame(width: 1, height: 64)
                    .padding(.vertical, -16)
                HStack(spacing: gap) {
                    PaneAddress(pane: window.panes[1], window: window)
                    // The trailing buttons bring their own capsules.
                    trailing()
                }
                .padding(.leading, gap)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minX } action: { originX = $0 }
    }
}

/// One pane's arrows and path in the two-pane header, a full gap in from both pane edges. A narrow pane drops Forward and then
/// the arrows, so the path keeps room to be read. Clicking it makes that pane the active one.
struct PaneAddress: View {
    @ObservedObject var pane: PaneModel
    let window: WindowModel

    var body: some View {
        let tab = pane.activeTab
        ViewThatFits(in: .horizontal) {
            row(tab, nav: true, forward: true)
            row(tab, nav: true, forward: false)
            row(tab, nav: false, forward: false)
        }
        .simultaneousGesture(TapGesture().onEnded { window.focus(pane) })
    }

    private func row(_ tab: TabModel, nav: Bool, forward: Bool) -> some View {
        HStack(spacing: HeaderBar<EmptyView>.gap) {
            if nav {
                HeaderNavButtons(tab: tab, showForward: forward)
                    .headerCapsule()
                    // The bar gives way, also while it is a text field: it never covers the arrows.
                    .layoutPriority(1)
            }
            PathBar(tab: tab, window: window, inToolbar: true)
                // A new bar for another tab: its typed path or search text is that tab's own.
                .id(tab.id)
                .addressBarWidth()
                .clipShape(Capsule())
                .glassEffect(.regular, in: Capsule())
        }
    }
}

/// "Sort by" for every view: the key and the direction.
struct SortMenu: View {
    @ObservedObject var tab: TabModel

    var body: some View {
        Menu {
            Picker("Sort By", selection: Binding(get: { tab.sortOrder.key }, set: { tab.sortOrder.key = $0 })) {
                ForEach(keys) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
            Divider()
            Picker("Order", selection: Binding(get: { tab.sortOrder.ascending }, set: { tab.sortOrder.ascending = $0 })) {
                Text("Ascending").tag(true)
                Text("Descending").tag(false)
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "arrow.up.arrow.down").font(.system(size: HeaderBar<EmptyView>.iconSize, weight: .regular))
                .headerSlot()
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(String(localized: "Sort By"))
        .help(tab.sortOrder.ascending
              ? String(localized: "Sorting: \(tab.sortOrder.key.title), ascending", comment: "Tooltip; the placeholder is a sort key such as Name or Size.")
              : String(localized: "Sorting: \(tab.sortOrder.key.title), descending", comment: "Tooltip; the placeholder is a sort key such as Name or Size."))
    }

    private var keys: [SortKey] {
        if case .recents = VirtualLocation(tab.url) { return SortKey.allCases }
        return SortKey.folderKeys
    }
}

/// Back, forward and up for the window header. Each button carries its own accessibility label:
/// the toolbar item takes the first button's ("Back"), and once at launch every header button
/// was announced with it.
struct HeaderNavButtons: View {
    @ObservedObject var tab: TabModel
    var showForward = true

    var body: some View {
        HStack(spacing: 2) {
            Button { tab.goBack() } label: { Label("Back", systemImage: "chevron.left") }
                .disabled(!tab.canGoBack).help("Back").accessibilityLabel(String(localized: "Back"))
            if showForward {
                Button { tab.goForward() } label: { Label("Forward", systemImage: "chevron.right") }
                    .disabled(!tab.canGoForward).help("Forward").accessibilityLabel(String(localized: "Forward"))
            }
            Button { tab.goUp() } label: { Label("Up", systemImage: "arrow.up") }
                .disabled(!tab.canGoUp).help("Enclosing folder").accessibilityLabel(String(localized: "Up"))
        }
        .labelStyle(.iconOnly)
        .font(.system(size: HeaderBar<EmptyView>.iconSize, weight: .regular))
        .frame(minWidth: 0)
        .buttonStyle(HeaderIconButtonStyle())
    }
}

/// Toolbar-sized icon button: same size and colour for every header icon.
struct HeaderIconButtonStyle: ButtonStyle {
    /// Width of one icon slot in the header.
    static let slot: CGFloat = 32
    var selected = false
    func makeBody(configuration: Configuration) -> some View {
        HeaderIcon(selected: selected, pressed: configuration.isPressed) { configuration.label }
    }
}

/// One header icon: a fixed slot with the same hover, press and selected highlight as the
/// toolbar's own buttons.
struct HeaderIcon<Content: View>: View {
    var selected = false
    var pressed = false
    @ViewBuilder let content: () -> Content
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        content()
            .frame(width: HeaderIconButtonStyle.slot - 4, height: HeaderBar<EmptyView>.height - 8)
            .background(Capsule().fill(Color.primary.opacity(highlight)))
            .frame(width: HeaderIconButtonStyle.slot)
            .contentShape(Rectangle())
            .foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.5))
            .onHover { hover = $0 && enabled }
    }

    private var highlight: Double {
        // Stronger with Increase Contrast, so the selected view button stands out.
        let boost = contrast == .increased ? 2.0 : 1.0
        if pressed { return 0.2 * boost }
        if selected { return (hover ? 0.16 : 0.12) * boost }
        return hover ? 0.08 * boost : 0
    }
}

/// Sort, new tab and the view switch for the window header (one pane).
struct HeaderViewControls: View {
    @ObservedObject var tab: TabModel
    var newTab: (() -> Void)?

    // Every control gets the same slot, so the spacing matches the file actions next to it.
    var body: some View {
        HStack(spacing: 0) {
            // Plain menu: outside the toolbar a Menu draws its own bezel.
            HeaderIcon { SortMenu(tab: tab).menuStyle(.button).buttonStyle(.plain) }
            if let newTab {
                // The tab symbol Safari uses: a bare + would read as "new file or folder".
                Button(action: newTab) { Image(systemName: "plus.square.on.square").font(.system(size: HeaderBar<EmptyView>.iconSize, weight: .regular)) }
                    .buttonStyle(HeaderIconButtonStyle())
                    .help(Tips.newTab)
                    .accessibilityLabel("New Tab")
            }
            ForEach(ViewMode.allCases) { mode in
                Button { tab.setViewMode(mode) } label: {
                    Image(systemName: mode.symbol).font(.system(size: HeaderBar<EmptyView>.iconSize, weight: .regular))
                }
                .buttonStyle(HeaderIconButtonStyle(selected: tab.viewMode == mode))
                .accessibilityLabel(mode == .details ? String(localized: "Details View") : String(localized: "Icons View"))
                .accessibilityAddTraits(tab.viewMode == mode ? .isSelected : [])
                .help(viewHelp(mode))
            }
        }
        .foregroundStyle(.primary)
    }

    /// The view switch's hover text: what the view is, or what a click switches to.
    private func viewHelp(_ mode: ViewMode) -> String {
        switch (mode, tab.viewMode == mode) {
        case (.details, true): return String(localized: "Details view")
        case (.icons, true): return String(localized: "Icons view")
        case (.details, false): return String(localized: "Switch to details view")
        case (.icons, false): return String(localized: "Switch to icons view")
        }
    }
}

/// The window header with one pane: arrows, path, and sort / new tab / view switch,
/// each in its own glass capsule.
///
/// The path keeps at least `minPathWidth`. When the window is too narrow for that, the chosen
/// buttons leave the header from the right, then the sort / new tab / view capsule. Everything
/// that leaves is still in the ≡ menu, which always stays.
struct HeaderBar<Actions: View>: View {
    let window: WindowModel
    @ObservedObject var tab: TabModel
    var newTab: (() -> Void)?
    /// How many buttons the actions can show at most.
    var buttonCount: Int = 0
    /// The header's width, from the window (MainView sets the same width on the header). Not
    /// measured here: a measured width arrives a frame late and the header flickered between
    /// two layouts.
    var width: CGFloat
    /// The buttons and the ≡ menu, given how many of the buttons fit.
    @ViewBuilder var actions: (Int) -> Actions

    /// One gap for everything: between capsules, and (via BambooHeader) at the window edges.
    static var gap: CGFloat { 8 }
    /// Height of every capsule in the header.
    static var height: CGFloat { 32 }
    /// Point size of every header icon.
    static var iconSize: CGFloat { 13 }
    /// The narrowest the path gets before buttons make room for it.
    static var minPathWidth: CGFloat { 320 }


    var body: some View {
        let (buttons, viewControls) = fit(in: width)
        // In the narrowest window Forward goes too (it is in Go > Forward and ⌘]), so the path
        // keeps a readable width.
        let forward = viewControls || width - Self.gap * 4 - HeaderIconButtonStyle.slot * 4 - 16 >= 200
        row(buttons: buttons, viewControls: viewControls, forward: forward)
    }

    /// How many buttons, and whether the sort / view capsule, fit beside a path of at least
    /// `minPathWidth`. Plain arithmetic over the fixed slot widths: measuring every variant
    /// (ViewThatFits) on each step of a window resize made the resize stutter.
    private func fit(in width: CGFloat) -> (buttons: Int, viewControls: Bool) {
        guard width > 0 else { return (buttonCount, true) }
        let slot = HeaderIconButtonStyle.slot, gap = Self.gap
        func capsule(_ slots: Int, spacing: CGFloat = 0) -> CGFloat {
            CGFloat(slots) * slot + CGFloat(max(slots - 1, 0)) * spacing + 8
        }
        // Leading margin, back / forward / up, the path's gap, and the ≡ menu with its gap.
        let base = gap + capsule(3, spacing: 2) + gap + gap + capsule(1)
        let viewControls = gap + capsule(newTab == nil ? 3 : 4)
        for shown in stride(from: buttonCount, through: 0, by: -1) {
            let buttons = shown > 0 ? gap + capsule(shown) : 0
            if width - base - viewControls - buttons >= Self.minPathWidth { return (shown, true) }
        }
        return (0, false)
    }

    private func row(buttons: Int, viewControls: Bool, forward: Bool) -> some View {
        HStack(spacing: Self.gap) {
            HeaderNavButtons(tab: tab, showForward: forward)
                .headerCapsule()
                // The bar gives way, also while it is a text field: it never covers the arrows.
                .layoutPriority(1)
            PathBar(tab: tab, window: window, inToolbar: true)
                // A new bar for another tab: the search field kept the first tab's text when
                // two tabs were both searching.
                .id(tab.id)
                .frame(maxWidth: .infinity)
                .clipShape(Capsule())
                .glassEffect(.regular, in: Capsule())
            if viewControls {
                HeaderViewControls(tab: tab, newTab: newTab)
                    .headerCapsule()
            }
            // The actions bring their own capsules (the chosen buttons, then the ≡ menu).
            actions(buttons)
        }
        // Space from the sidebar edge, the same as between the capsules.
        .padding(.leading, Self.gap)
    }
}

/// A header icon: SF Symbol at the header's size.
struct HeaderSymbol: View {
    let name: String
    let label: String
    init(_ name: String, label: String) { self.name = name; self.label = label }
    var body: some View {
        Image(systemName: name).font(.system(size: HeaderBar<EmptyView>.iconSize, weight: .regular)).accessibilityLabel(label)
    }
}

extension View {
    /// Fills one header icon slot and makes all of it clickable (for menus, whose label is
    /// otherwise only as big as its glyph).
    func headerSlot() -> some View {
        self.frame(width: HeaderIconButtonStyle.slot - 4, height: HeaderBar<EmptyView>.height - 8)
            .contentShape(Rectangle())
    }

    /// The glass capsule around a group of header icons, with the same inset on both ends.
    func headerCapsule() -> some View {
        self.padding(.horizontal, 4)
            .frame(height: HeaderBar<EmptyView>.height)
            .glassEffect(.regular, in: Capsule())
    }
}

/// Its own view: it must follow the search (running or not), which the field does not observe.
private struct SearchSubfoldersButton: View {
    @ObservedObject var search: ServerSearch
    let text: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { Text("Search Subfolders") }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || search.isRunning)
            .help("Search the folders below this one on the server (Return)")
    }
}

/// The path bar while searching: a field, results as you type, Esc or ✕ goes back to the folder.
struct SearchField: View {
    @ObservedObject var tab: TabModel
    /// Redraws the placeholder when a server is renamed.
    @ObservedObject private var servers = ServerStore.shared
    @ObservedObject private var names = LocalNames.shared
    @State private var text: String
    /// The text Return last searched for, so the search that follows the typing does not run
    /// the same one again.
    @State private var submitted: String?
    /// The text this field last gave to the tab, to tell the tab's own echo from a change made elsewhere.
    @State private var pushed: String?
    @FocusState private var focused: Bool

    init(tab: TabModel) {
        self.tab = tab
        _text = State(initialValue: tab.searchText ?? "")
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .focused($focused)
                .onSubmit { submitted = text; tab.submitSearch(text) }
                .onExitCommand { tab.escapeSearch() }
            if tab.isLoading && tab.isSearch { ProgressView().controlSize(.mini) }
            if tab.isServerSearch {
                // Typing filters the open folder; the folders below are only searched on request.
                SearchSubfoldersButton(search: tab.serverSearch, text: text) { submitted = text; tab.submitSearch(text) }
            }
            Button { saveSearch() } label: {
                Image(systemName: "plus.magnifyingglass").foregroundStyle(.secondary)
                    .accessibilityLabel(String(localized: "Save Search"))
            }
                .buttonStyle(.plain)
                .disabled(!canSave)
                .help("Save this search in the sidebar")
            Button { tab.endSearch() } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    .accessibilityLabel(String(localized: "End Search"))
            }
                .buttonStyle(.plain)
                .help("End the search (Esc)")
        }
        .onAppear { DispatchQueue.main.async { focused = true } }
        .onReceive(NotificationCenter.default.publisher(for: .focusSearch)) { note in
            if (note.object as? TabModel) === tab { focused = true }
        }
        // A saved search or anything else that sets the text: the field shows it (typing is not overwritten).
        .onChange(of: tab.searchText) { _, new in
            guard let new, new != text, new != pushed else { return }
            submitted = new
            pushed = new
            text = new
        }
        // Results follow the typing after a short pause.
        .task(id: text) {
            if submitted != text { submitted = nil }
            guard tab.searchText != text else { return }
            pushed = text
            tab.searchText = text
            try? await Task.sleep(for: .milliseconds(350))
            if !Task.isCancelled, tab.searchText != nil, submitted != text { tab.runSearch(text) }
        }
    }

    private var canSave: Bool {
        guard let scope = tab.searchScope, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return scope.isFileURL || ServerSearch.address(of: scope) != nil
    }

    /// Asks for a name (text and folder to start with) and keeps the search in the sidebar list.
    /// On a server the address of the folder is kept (never a password), not a path of this Mac.
    private func saveSearch() {
        guard canSave, let scope = tab.searchScope else { return }
        let folder = scope.path
        let address = scope.isFileURL ? nil : ServerSearch.address(of: scope)
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = Alerts.ask(String(localized: "Save this search as", comment: "Asks for the name of a saved search"),
                              value: SavedSearch.defaultName(text: clean, folder: folder, host: address == nil ? nil : ServerStore.shared.displayName(for: scope)),
                              button: String(localized: "Save"))
        guard let name else { return }
        SavedSearchStore.shared.add(name: name, text: clean, folder: folder, address: address)
    }

    private var prompt: String {
        String(localized: "Search in \(ServerStore.shared.title(for: tab.searchScope ?? tab.url))", comment: "Search field placeholder; the placeholder is a folder name.")
    }
}


/// Behind a header drawn as window content: a double click on an empty spot does what a double
/// click on a title bar does (System Settings > Desktop & Dock: Fill, Zoom, Minimize or nothing),
/// a drag moves the window. AppKit does this only for its own title bar, and the header covers it.
/// The setting is the undocumented global default AppleActionOnDoubleClick, read the way other
/// apps with their own title bar read it (Zed); a missing value means Zoom.
struct TitleBarClicks: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { ClickView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class ClickView: NSView {
        override var mouseDownCanMoveWindow: Bool { false }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            if event.clickCount == 2 {
                Self.titleBarDoubleClick(window)
            } else {
                window.performDrag(with: event)
            }
        }

        static func titleBarDoubleClick(_ window: NSWindow) {
            let action = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleActionOnDoubleClick"] as? String
            switch action {
            case "None":
                return
            case "Minimize":
                if window.styleMask.contains(.miniaturizable) { window.miniaturize(nil) }
            case "Fill":
                guard window.styleMask.contains(.resizable), !restore(window) else { return }
                remember(window)
                // AppKit's own Fill (private, honours "Tiled windows have margins"); zoom if absent.
                let fill = NSSelectorFromString("_zoomFill:")
                if window.responds(to: fill) { window.perform(fill, with: nil) } else { window.zoom(nil) }
            default:
                guard window.styleMask.contains(.resizable), !restore(window) else { return }
                remember(window)
                window.zoom(nil)
            }
        }

        /// The frame before the last fill or zoom, per window. AppKit's zoom: did not shrink the
        /// window back when called from here (isZoomed stayed true), so the way back is kept here.
        @MainActor private static var before: [ObjectIdentifier: NSRect] = [:]

        private static func remember(_ window: NSWindow) {
            before[ObjectIdentifier(window)] = window.frame
        }

        /// Back to the remembered frame when the window still fills its screen.
        private static func restore(_ window: NSWindow) -> Bool {
            let id = ObjectIdentifier(window)
            guard let back = before[id], let screen = window.screen?.visibleFrame else { return false }
            let filled = window.frame.width >= screen.width - 40 && window.frame.height >= screen.height - 40
            before[id] = nil
            guard filled else { return false }
            window.setFrame(back, display: true, animate: true)
            return true
        }
    }
}
