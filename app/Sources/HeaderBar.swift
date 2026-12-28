import AppKit
import SwiftUI

/// A menu in the header behind one symbol. Its entries are made when it is drawn (ViewActions), from
/// the tab and the settings it follows.
struct HeaderMenuButton: View {
    enum Kind { case new, view, more }
    let kind: Kind
    @ObservedObject var window: WindowModel
    @ObservedObject var tab: TabModel
    @ObservedObject private var settings = Settings.shared

    var body: some View {
        HeaderIcon(width: kind == .view ? HeaderFit.viewSlot : HeaderIconButtonStyle.slot) {
            Menu {
                LazyMenu { ActionMenuContent(actions: actions) }
            } label: {
                // The whole slot opens the menu, not only the small glyph in its middle.
                label.headerSlot(width: kind == .view ? HeaderFit.viewSlot : HeaderIconButtonStyle.slot)
            }
            .menuIndicator(.hidden)
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel(title)
        }
        .help(tip)
    }

    private var actions: [FileAction] {
        switch kind {
        case .new: return ViewActions.newItems(tab)
        case .view: return ViewActions.viewMenu(tab, pane: window.activePaneIndex)
        case .more:
            // With one pane this stands for all three buttons, with two the Two Panes button is beside it.
            // Two panes with one tab each have no tab strip, and so no button for a new one.
            return (window.dualPane ? [ViewActions.newTab(window), .separator] : []) + ViewActions.newItems(tab) + [.separator] + ViewActions.viewMenu(tab, pane: window.activePaneIndex)
                + (window.dualPane ? [] : [.separator, ViewActions.twoPanes(window)])
        }
    }

    @ViewBuilder private var label: some View {
        switch kind {
        case .new: HeaderSymbol("plus", label: title)
        case .view:
            HStack(spacing: 4) {
                HeaderSymbol(tab.shownMode.symbol, label: title)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
            }
        case .more: HeaderSymbol("line.3.horizontal", label: title)
        }
    }

    private var title: String {
        switch kind {
        case .new: return String(localized: "New", comment: "The + button of the header: New Folder, New Text File")
        case .view: return String(localized: "View", comment: "Menu and button: how the folder is shown")
        case .more: return String(localized: "Menu")
        }
    }

    private var tip: String {
        switch kind {
        case .new: return String(localized: "New folder or text file")
        case .view: return title
        case .more: return Tips.menu
        }
    }
}

/// Hover texts for the header buttons. A toggle says what a click will do now.
@MainActor
enum Tips {
    static var search: String { String(localized: "Search this folder and its subfolders by name") }
    static var searchNotHere: String { String(localized: "Search works in folders on this Mac, on mounted shares and on SFTP, FTP and S3 servers") }
    static var reload: String { String(localized: "Reload this folder") }
    static var share: String { String(localized: "Share the selected files: AirDrop, Messages, Mail…") }
    static var shareNothing: String { String(localized: "Share: select files first") }
    static var twoPanes: String { String(localized: "Two panes side by side, for copying between folders") }
    static var onePane: String { String(localized: "Back to one pane") }
    static var previewOn: String { String(localized: "Show the preview for the selected file") }
    static var previewOff: String { String(localized: "Hide the preview") }
    static var connect: String { String(localized: "Connect to a server: SMB, NFS, WebDAV, SFTP, FTP, S3") }
    static var menu: String { String(localized: "New items, view and sort order of the active pane") }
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

/// The window header with two panes: each pane's arrows and path sit above that pane,
/// and at the end are the ≡ menu, for the active pane, and the button back to one pane.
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

/// Back and forward for the window header. (Up left it on 2026-12-27: the folder above is the path's
/// previous part, Go > Enclosing Folder and ⌘↑.) Each button carries its own accessibility label:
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
    static let slot: CGFloat = HeaderFit.slot
    var selected = false
    /// On, and drawn filled with the accent colour (Two Panes).
    var filled = false
    func makeBody(configuration: Configuration) -> some View {
        HeaderIcon(selected: selected, filled: filled, pressed: configuration.isPressed) { configuration.label }
    }
}

/// One header icon: a fixed slot with the same hover, press and selected highlight as the
/// toolbar's own buttons.
struct HeaderIcon<Content: View>: View {
    var width: CGFloat = HeaderIconButtonStyle.slot
    var selected = false
    var filled = false
    var pressed = false
    @ViewBuilder let content: () -> Content
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        content()
            .frame(width: width - 4, height: HeaderBar<EmptyView>.height - 8)
            .background(Capsule().fill(filled ? AnyShapeStyle(Color.bambooTint.opacity(pressed ? 0.75 : hover ? 0.88 : 1))
                                              : AnyShapeStyle(Color.primary.opacity(highlight))))
            .frame(width: width)
            .contentShape(Rectangle())
            .foregroundStyle(filled ? Color.onBambooTint : enabled ? Color.primary : Color.secondary.opacity(0.5))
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

/// The window header with one pane: arrows, the path with the search magnifier, and one capsule with +,
/// View, the buttons added in Settings and Two Panes. In a very narrow window ≡ takes the capsule's place.
struct HeaderBar<Actions: View>: View {
    let window: WindowModel
    @ObservedObject var tab: TabModel
    /// How many buttons were added in Settings.
    var buttonCount: Int = 0
    /// The header's width, from the window (MainView sets the same width on the header). Not
    /// measured here: a measured width arrives a frame late and the header flickered between
    /// two layouts.
    var width: CGFloat
    /// The capsule at the end, given what fits.
    @ViewBuilder var actions: (HeaderFit) -> Actions

    /// One gap for everything: between capsules, and (via BambooHeader) at the window edges.
    static var gap: CGFloat { HeaderFit.gap }
    /// Height of every capsule in the header.
    static var height: CGFloat { 32 }
    /// Point size of every header icon.
    static var iconSize: CGFloat { 13 }

    var body: some View {
        let fit = HeaderFit(width: width, extras: buttonCount)
        HStack(spacing: Self.gap) {
            HeaderNavButtons(tab: tab, showForward: fit.forward)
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
            actions(fit).headerCapsule()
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
    /// The hover text of a row that has buttons or marks with texts of their own. `help` on the row itself
    /// covers theirs: the close button of a tab showed the folder's path, a server's warning its address.
    /// Goes before the row's `contentShape`, which would cover this one.
    func helpBehind(_ text: String) -> some View {
        self.background { Color.clear.contentShape(Rectangle()).help(text).accessibilityHidden(true) }
            .accessibilityHint(text)
    }

    /// Fills one header icon slot and makes all of it clickable (for menus, whose label is
    /// otherwise only as big as its glyph).
    func headerSlot(width: CGFloat = HeaderIconButtonStyle.slot) -> some View {
        self.frame(width: width - 4, height: HeaderBar<EmptyView>.height - 8)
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
