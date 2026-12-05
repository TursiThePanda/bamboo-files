import AppKit
import SwiftUI

/// One pane: tab strip, navigation bar with the path, and the file list.
struct PaneView: View {
    @ObservedObject var pane: PaneModel
    @ObservedObject var window: WindowModel
    let isActive: Bool

    var body: some View {
        VStack(spacing: 0) {
            // The tab bar appears from the second tab on; with one tab the + sits in the navigation bar.
            if pane.tabs.count > 1 {
                TabStrip(pane: pane, window: window, isActive: isActive)
            }
            TabContent(tab: pane.activeTab, pane: pane, window: window,
                       newTab: pane.tabs.count > 1 ? nil : { pane.newTab(); window.focus(pane) })
                .id(pane.activeTabID)
        }
        .overlay(alignment: .top) {
            if window.dualPane {
                Rectangle().fill(isActive ? Color.bambooTint : .clear).frame(height: 2)
            }
        }
        .simultaneousGesture(TapGesture().onEnded { window.focus(pane) })
    }
}

private struct TabContent: View {
    @ObservedObject var tab: TabModel
    let pane: PaneModel
    @ObservedObject var window: WindowModel
    /// Set when the pane has a single tab: the navigation bar then shows the + itself.
    var newTab: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            // With one pane this bar is in the window header instead (see MainView).
            if window.dualPane {
                NavigationBar(tab: tab, newTab: newTab)
                    .background(TabColors.page)
                Divider()
            }
            ZStack {
                switch tab.viewMode {
                case .details: DetailsView(tab: tab, window: window, pane: pane)
                case .icons: IconsView(tab: tab, window: window, pane: pane)
                }
                if tab.error != nil, TrashStore.shared.contains(tab.url) {
                    ContentUnavailableView {
                        Label("Bamboo cannot read the Trash", systemImage: "trash")
                    } description: {
                        Text("macOS lets only apps with Full Disk Access look inside the Trash. Turn it on for Bamboo, then reopen the Trash.")
                    } actions: {
                        Button("Open Full Disk Access Settings") { TrashStore.openFullDiskAccessSettings() }
                    }
                } else if let error = tab.error {
                    ContentUnavailableView("Cannot open this folder", systemImage: "exclamationmark.triangle",
                                           description: Text(error))
                } else if tab.isLoading && tab.items.isEmpty {
                    ProgressView().controlSize(.small)
                } else if tab.items.isEmpty {
                    Text("Empty folder").foregroundStyle(.secondary)
                }
            }
            Divider()
            StatusLine(tab: tab)
        }
    }
}

/// Browser-style tab strip: the active tab is joined to the folder view below it,
/// the others sit flat on a darker strip, split by thin lines.
private struct TabStrip: View {
    @ObservedObject var pane: PaneModel
    @ObservedObject var window: WindowModel
    let isActive: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(Array(pane.tabs.enumerated()), id: \.element.id) { index, tab in
                let active = tab.id == pane.activeTabID
                // A line between two inactive tabs, as in a browser.
                let nextActive = index + 1 < pane.tabs.count && pane.tabs[index + 1].id == pane.activeTabID
                TabButton(tab: tab, active: active, canClose: pane.tabs.count > 1,
                          hint: hint(for: tab),
                          divider: !active && !nextActive && index + 1 < pane.tabs.count,
                          select: { pane.activeTabID = tab.id; window.focus(pane) },
                          close: { pane.closeTab(tab.id) })
                    .zIndex(active ? 1 : 0)
            }
            Button { pane.newTab(); window.focus(pane) } label: {
                Image(systemName: "plus").font(.system(size: 12, weight: .medium)).frame(width: 26, height: 26)
            }
            .buttonStyle(.borderless)
            .help("New tab (⌘T)")
            .padding(.leading, 4)
            .padding(.bottom, 2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.top, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The parent folder's name, when another tab shows a folder with the same name.
    private func hint(for tab: TabModel) -> String? {
        guard tab.url.isFileURL,
              pane.tabs.contains(where: { $0.id != tab.id && $0.title == tab.title && $0.url != tab.url }) else { return nil }
        return tab.url.deletingLastPathComponent().lastPathComponent
    }
}

private struct TabButton: View {
    @ObservedObject var tab: TabModel
    let active: Bool
    let canClose: Bool
    /// Shown after the name when another tab has the same name ("funny  NAS").
    let hint: String?
    let divider: Bool
    let select: () -> Void
    let close: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 6) {
            if let place = VirtualLocation(tab.url) {
                Image(systemName: place.symbol).font(.system(size: 11)).frame(width: 14, height: 14)
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: tab.url.path))
                    .resizable().frame(width: 14, height: 14)
            }
            Text(tab.title).lineLimit(1).truncationMode(.middle).font(.callout)
            if let hint {
                Text(hint).lineLimit(1).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if canClose {
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).frame(width: 16, height: 16)
                }
                .buttonStyle(.borderless)
                .opacity(hover || active ? 1 : 0)
                .help("Close tab (⌘W)")
            }
        }
        .foregroundStyle(active ? .primary : .secondary)
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(height: 28)
        .frame(minWidth: 90, maxWidth: 220)
        .background {
            ZStack {
                BrowserTabShape()
                    .fill(active ? TabColors.page : (hover ? TabColors.hover : .clear))
                if active {
                    // A hairline along the top and sides, open at the bottom where the tab joins the bar.
                    BrowserTabShape(open: true).stroke(TabColors.edge, lineWidth: 0.5)
                }
            }
            .padding(.horizontal, -BrowserTabShape.flare)
        }
        .overlay(alignment: .trailing) {
            if divider {
                Rectangle().fill(TabColors.edge).frame(width: 1, height: 14)
            }
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(perform: select)
        .help(tab.url.isFileURL ? tab.url.path : tab.title)
    }
}

/// Colours of the tab strip. Light tints over the window's own background, so the strip
/// matches the rest of the UI in light and dark mode. The active tab and the bar under it
/// share `page`, so they read as one sheet.
enum TabColors {
    static let page = Color.primary.opacity(0.07)
    static let hover = Color.primary.opacity(0.035)
    static let edge = Color(nsColor: .separatorColor)
}

/// A browser tab: rounded top corners and bottom corners that flare out into the view below.
struct BrowserTabShape: Shape {
    static let flare: CGFloat = 6
    private let radius: CGFloat = 7
    /// Leave out the bottom edge (for drawing the outline).
    var open = false

    func path(in rect: CGRect) -> Path {
        let f = Self.flare, r = radius
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.minX + f, y: rect.maxY - f), control: CGPoint(x: rect.minX + f, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + f, y: rect.minY + r))
        p.addQuadCurve(to: CGPoint(x: rect.minX + f + r, y: rect.minY), control: CGPoint(x: rect.minX + f, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - f - r, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - f, y: rect.minY + r), control: CGPoint(x: rect.maxX - f, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - f, y: rect.maxY - f))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.maxY), control: CGPoint(x: rect.maxX - f, y: rect.maxY))
        if !open { p.closeSubpath() }
        return p
    }
}

/// Back, forward, up, the path, and the view switch.
struct NavigationBar: View {
    @ObservedObject var tab: TabModel
    var newTab: (() -> Void)?

    var body: some View {
        HStack(spacing: 6) {
            Button { tab.goBack() } label: { Image(systemName: "chevron.left") }
                .disabled(!tab.canGoBack).help("Back (⌘[)")
            Button { tab.goForward() } label: { Image(systemName: "chevron.right") }
                .disabled(!tab.canGoForward).help("Forward (⌘])")
            Button { tab.goUp() } label: { Image(systemName: "arrow.up") }
                .disabled(!tab.canGoUp).help("Up (⌘↑ or ⌫)")
            PathBar(tab: tab)
            SortMenu(tab: tab)
            if let newTab {
                Button(action: newTab) { Image(systemName: "plus").font(.system(size: 12, weight: .medium)) }
                    .help("New tab (⌘T)")
                    .padding(.horizontal, 2)
            }
            ViewModeControl(mode: Binding(get: { tab.viewMode }, set: { tab.setViewMode($0) }))
                .fixedSize()
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
    }
}

/// Breadcrumbs that turn into a text field on click or ⌘L, like the Windows Explorer address bar.
struct PathBar: View {
    @ObservedObject var tab: TabModel
    /// In the window header the toolbar draws the capsule; the bar then adds no frame of its own.
    var inToolbar = false
    @State private var editing = false
    @State private var text = ""
    @State private var invalid = false
    @FocusState private var fieldFocused: Bool

    var body: some View {
        Group {
            if editing {
                TextField("Path or smb:// address", text: $text)
                    .textFieldStyle(.plain)
                    .focused($fieldFocused)
                    .onSubmit(submit)
                    .onExitCommand { editing = false }
                    .onChange(of: fieldFocused) { _, now in if !now { editing = false } }
                    .onAppear { fieldFocused = true }
            } else {
                crumbs
            }
        }
        // In the header the first segment runs to the capsule's edge, so its hover tint fills it.
        .padding(.horizontal, editing || !inToolbar ? 8 : 0)
        .frame(height: inToolbar ? 36 : 26)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(inToolbar && !editing ? Color.clear : Color(nsColor: .textBackgroundColor).opacity(editing ? 1 : 0.6),
                    in: RoundedRectangle(cornerRadius: inToolbar ? 13 : 6))
        .overlay(RoundedRectangle(cornerRadius: inToolbar ? 13 : 6)
            .stroke(invalid ? Color.red : (inToolbar ? Color.clear : Color.secondary.opacity(0.25))))
        .onReceive(NotificationCenter.default.publisher(for: .editPath)) { note in
            if (note.object as? TabModel) === tab { startEditing() }
        }
    }

    /// Linux-style breadcrumbs (Nautilus, Dolphin): a home button, then one button per folder,
    /// the current one highlighted. Left-aligned; when too long, scrolled so the end stays visible.
    private var crumbs: some View {
        let parts = components(of: tab.url)
        return GeometryReader { geo in
            ScrollView(.horizontal, showsIndicators: false) {
                // Arrow segments: each folder points into the next one, overlapping by the tip.
                HStack(spacing: -ArrowSegment.tip + 2) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                        Crumb(part: part, isFirst: index == 0, isCurrent: index == parts.count - 1) { tab.go(to: part.url) }
                            .zIndex(Double(parts.count - index))
                    }
                    Spacer(minLength: 24)
                }

                .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(perform: startEditing)
            }
            .defaultScrollAnchor(.trailing)
        }
    }

    private func startEditing() {
        text = tab.url.displayPath
        invalid = false
        editing = true
    }

    private func submit() {
        let raw = text.trimmingCharacters(in: .whitespaces)
        if let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
           ["smb", "nfs", "https", "http", "webdav", "davs"].contains(scheme) {
            editing = false
            ConnectRequest.open(address: raw)
            return
        }
        let path = (raw as NSString).expandingTildeInPath
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDir) {
            let url = URL(fileURLWithPath: path)
            if isDir.boolValue {
                tab.go(to: url)
            } else {
                tab.go(to: url.deletingLastPathComponent())
                tab.selection = [url]
            }
            editing = false
            invalid = false
        } else {
            invalid = true
            NSSound.beep()
        }
    }

    private func components(of url: URL) -> [CrumbPart] {
        if let virtual = VirtualLocation(url) {
            return [CrumbPart(name: virtual.title, url: url, symbol: virtual.symbol)]
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        var list: [CrumbPart] = []
        var current = url.standardizedFileURL
        while true {
            if current == home {
                // The home folder is a house icon, like in Linux file managers.
                list.insert(CrumbPart(name: home.lastPathComponent, url: current, symbol: "house.fill"), at: 0)
                break
            }
            let isRoot = current.path == "/"
            let isVolume = current.volumeURL?.standardizedFileURL == current
            let symbol = isRoot ? "internaldrive.fill" : (isVolume ? "externaldrive.fill" : nil)
            list.insert(CrumbPart(name: isRoot ? current.displayName : current.lastPathComponent, url: current, symbol: symbol), at: 0)
            // Stop at a disk: /Volumes/home shows as "home", not "Macintosh HD › Volumes › home".
            if isRoot || isVolume { break }
            current = current.deletingLastPathComponent()
        }
        return list
    }
}

struct CrumbPart {
    let name: String
    let url: URL
    var symbol: String? = nil
}

private struct Crumb: View {
    let part: CrumbPart
    let isFirst: Bool
    let isCurrent: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol = part.symbol { Image(systemName: symbol).font(.caption) }
                // A house alone is enough for home; other folders show their name.
                if part.symbol != "house.fill" || isCurrent { Text(part.name).lineLimit(1) }
            }
            .padding(.leading, isFirst ? 14 : ArrowSegment.tip + 7)
            .padding(.trailing, ArrowSegment.tip + 6)
            .frame(maxHeight: .infinity)
            .background {
                // Glass cut into arrow pieces: every folder is a tinted piece, the gap between
                // two pieces is the separator (David's pick, variant C, 2026-12-05).
                ArrowSegment(notched: !isFirst).fill(fill)
            }
            .foregroundStyle(isCurrent ? Color.primary : Color.secondary)
            .fontWeight(isCurrent ? .semibold : .regular)
            .contentShape(ArrowSegment(notched: !isFirst))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(part.url.isFileURL ? part.url.path : part.name)
        .dropDestination(for: URL.self) { urls, _ in
            guard part.url.isFileURL else { return false }
            FileQueue.shared.copyOrMove(urls, to: part.url)
            return true
        }
    }


    private var fill: Color {
        if isCurrent { return Color.bambooTint.opacity(hover ? 0.36 : 0.28) }
        return Color.primary.opacity(hover ? 0.13 : 0.06)
    }
}


/// One segment of the path: pointed on the right, notched on the left where the previous
/// segment's tip fits in. The first segment has a rounded left end instead.
struct ArrowSegment: Shape {
    static let tip: CGFloat = 9
    var notched = true

    func path(in rect: CGRect) -> Path {
        let t = Self.tip, r: CGFloat = 5
        var p = Path()
        if notched {
            p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        } else {
            p.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        }
        p.addLine(to: CGPoint(x: rect.maxX - t, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.maxX - t, y: rect.maxY))
        if notched {
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX + t, y: rect.midY))
        } else {
            p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
            p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r), control: CGPoint(x: rect.minX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
            p.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        }
        p.closeSubpath()
        return p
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
            Image(systemName: "arrow.up.arrow.down").font(.system(size: 15, weight: .regular))
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Sort by \(tab.sortOrder.key.title.lowercased()), \(tab.sortOrder.ascending ? "ascending" : "descending")")
    }

    private var keys: [SortKey] {
        if case .recents = VirtualLocation(tab.url) { return SortKey.allCases }
        return SortKey.folderKeys
    }
}

private struct StatusLine: View {
    @ObservedObject var tab: TabModel

    var body: some View {
        HStack {
            Text(summary).font(.caption).foregroundStyle(.secondary)
            Spacer()
            if tab.isLoading { ProgressView().controlSize(.mini) }
            if let free = freeSpace { Text(free).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
    }

    private var summary: String {
        let count = tab.items.count
        let sel = tab.selectedItems
        if sel.isEmpty { return count == 1 ? "1 item" : "\(count) items" }
        let bytes = sel.compactMap(\.size).reduce(0, +)
        let size = bytes > 0 ? ", \(Format.size.string(fromByteCount: bytes))" : ""
        return "\(sel.count) of \(count) selected\(size)"
    }

    private var freeSpace: String? {
        guard let v = try? tab.url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]) else { return nil }
        // Network shares report 0 for "important usage"; fall back to the plain figure.
        let important = v.volumeAvailableCapacityForImportantUsage ?? 0
        let free = important > 0 ? important : v.volumeAvailableCapacity.map(Int64.init)
        return free.map { "\(Format.size.string(fromByteCount: $0)) free" }
    }
}

extension Notification.Name {
    static let editPath = Notification.Name("BambooEditPath")
    static let connectAddress = Notification.Name("BambooConnectAddress")
}

/// Opens the connect dialog with an address typed into the path bar.
enum ConnectRequest {
    static func open(address: String) {
        NotificationCenter.default.post(name: .connectAddress, object: address)
    }
}

extension FileQueue {
    /// Drop target helper: Finder's rule of move on the same disk, copy otherwise.
    func copyOrMove(_ urls: [URL], to folder: URL) {
        let sources = urls.filter { $0.deletingLastPathComponent().standardizedFileURL != folder.standardizedFileURL }
        guard !sources.isEmpty else { return }
        let op = DropRules.operation(sources: sources, folder: folder, mask: [.copy, .move])
        if op == .move { move(sources, to: folder) } else { copy(sources, to: folder) }
    }
}

/// Details / Icons switch. An AppKit segmented control, because only it can give
/// each segment its own hover text.
struct ViewModeControl: NSViewRepresentable {
    @Binding var mode: ViewMode

    func makeNSView(context: Context) -> NSSegmentedControl {
        let modes = ViewMode.allCases
        let control = NSSegmentedControl(
            images: modes.map { NSImage(systemSymbolName: $0.symbol, accessibilityDescription: $0.title)! },
            trackingMode: .selectOne, target: context.coordinator, action: #selector(Coordinator.changed(_:)))
        for (i, m) in modes.enumerated() {
            let key = m == .details ? "⌘1" : "⌘2"
            control.setToolTip("\(m.title) view (\(key))", forSegment: i)
        }
        control.segmentStyle = .automatic
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.parent = self
        if let i = ViewMode.allCases.firstIndex(of: mode), control.selectedSegment != i {
            control.selectedSegment = i
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject {
        var parent: ViewModeControl
        init(_ parent: ViewModeControl) { self.parent = parent }
        @MainActor @objc func changed(_ sender: NSSegmentedControl) {
            parent.mode = ViewMode.allCases[sender.selectedSegment]
        }
    }
}

/// Back, forward and up for the window header (one pane).
struct HeaderNavButtons: View {
    @ObservedObject var tab: TabModel

    var body: some View {
        HStack(spacing: 2) {
            Button { tab.goBack() } label: { Label("Back", systemImage: "chevron.left") }
                .disabled(!tab.canGoBack).help("Back (⌘[)")
            Button { tab.goForward() } label: { Label("Forward", systemImage: "chevron.right") }
                .disabled(!tab.canGoForward).help("Forward (⌘])")
            Button { tab.goUp() } label: { Label("Up", systemImage: "arrow.up") }
                .disabled(!tab.canGoUp).help("Up (⌘↑ or ⌫)")
        }
        .labelStyle(.iconOnly)
        .font(.system(size: 15, weight: .regular))
        .frame(minWidth: 0)
        .buttonStyle(HeaderIconButtonStyle())
    }
}

/// Toolbar-sized icon button: same size and colour for every header icon.
struct HeaderIconButtonStyle: ButtonStyle {
    /// Width of one icon slot in the header, the same as the toolbar's own buttons.
    static let slot: CGFloat = 40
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

    var body: some View {
        content()
            .frame(width: HeaderIconButtonStyle.slot - 4, height: 28)
            .background(Capsule().fill(Color.primary.opacity(highlight)))
            .frame(width: HeaderIconButtonStyle.slot)
            .contentShape(Rectangle())
            .foregroundStyle(enabled ? Color.primary : Color.secondary.opacity(0.5))
            .onHover { hover = $0 && enabled }
    }

    private var highlight: Double {
        if pressed { return 0.2 }
        if selected { return hover ? 0.16 : 0.12 }
        return hover ? 0.08 : 0
    }
}

/// Sort, new tab and the view switch for the window header (one pane).
struct HeaderViewControls: View {
    @ObservedObject var tab: TabModel
    var newTab: (() -> Void)?

    // Every control gets the same slot, so the spacing matches the file actions next to it.
    var body: some View {
        HStack(spacing: 0) {
            HeaderIcon { SortMenu(tab: tab) }
            if let newTab {
                Button(action: newTab) { Image(systemName: "plus").font(.system(size: 15, weight: .regular)) }
                    .buttonStyle(HeaderIconButtonStyle())
                    .help("New tab (⌘T)")
            }
            ForEach(ViewMode.allCases) { mode in
                Button { tab.setViewMode(mode) } label: {
                    Image(systemName: mode.symbol).font(.system(size: 15, weight: .regular))
                }
                .buttonStyle(HeaderIconButtonStyle(selected: tab.viewMode == mode))
                .help("\(mode.title) view (\(mode == .details ? "⌘1" : "⌘2"))")
            }
        }
        .foregroundStyle(.primary)
    }
}

/// The window header with one pane: arrows, path, and sort / new tab / view switch,
/// each in its own glass capsule.
struct HeaderBar<Actions: View>: View {
    @ObservedObject var tab: TabModel
    var newTab: (() -> Void)?
    @ViewBuilder var actions: () -> Actions

    /// One gap for everything: between capsules, and (via BambooHeader) at the window edges.
    static var gap: CGFloat { 8 }

    var body: some View {
        HStack(spacing: Self.gap) {
            HeaderNavButtons(tab: tab)
                .headerCapsule()
            PathBar(tab: tab, inToolbar: true)
                .clipShape(Capsule())
                .glassEffect(.regular, in: Capsule())
            HeaderViewControls(tab: tab, newTab: newTab)
                .headerCapsule()
            actions()
                .headerCapsule()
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
        Image(systemName: name).font(.system(size: 15, weight: .regular)).accessibilityLabel(label)
    }
}

extension View {
    /// The glass capsule around a group of header icons, with the same inset on both ends.
    func headerCapsule() -> some View {
        self.padding(.horizontal, 4)
            .frame(height: 36)
            .glassEffect(.regular, in: Capsule())
    }
}
