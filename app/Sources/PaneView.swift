import AppKit
import SwiftUI

/// One pane: tab strip, navigation bar with the path, and the file list.
struct PaneView: View {
    @ObservedObject var pane: PaneModel
    @ObservedObject var window: WindowModel
    let isActive: Bool

    var body: some View {
        VStack(spacing: 0) {
            // The tab bar appears from the second tab on; with one tab the + sits in the window header.
            if pane.tabs.count > 1 {
                TabStrip(pane: pane, window: window, isActive: isActive)
            }
            TabContent(tab: pane.activeTab, pane: pane, window: window)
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

    var body: some View {
        VStack(spacing: 0) {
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
                Image(systemName: "plus.square.on.square").font(.system(size: 12, weight: .medium)).frame(width: 26, height: 26)
            }
            .buttonStyle(.borderless)
            .help(Tips.newTab)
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
            }
            PathBar(tab: tab, inToolbar: true)
                .frame(minWidth: 140)
                .clipShape(Capsule())
                .glassEffect(.regular, in: Capsule())
        }
    }
}

/// Breadcrumbs that turn into a text field on click or ⌘L, like the Windows Explorer address bar.
struct PathBar: View {
    @ObservedObject var tab: TabModel
    /// In the window header the toolbar draws the capsule; the bar then adds no frame of its own.
    var inToolbar = false
    @State private var editing = false
    @State private var text = ""
    @State private var selection: TextSelection?
    @State private var invalid = false
    @FocusState private var fieldFocused: Bool

    var body: some View {
        Group {
            if tab.searchText != nil {
                SearchField(tab: tab)
            } else if editing {
                TextField("Path or smb:// address", text: $text, selection: $selection)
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
        .padding(.horizontal, editing || tab.searchText != nil || !inToolbar ? 8 : 0)
        .frame(height: inToolbar ? HeaderBar<EmptyView>.height : 26)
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
                .help("Click to type a path or copy the full path (⌘L)")
            }
            .contextMenu {
                Button("Copy Path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(fullPath, forType: .string)
                }
                Button("Edit Path", action: startEditing)
            }
            .defaultScrollAnchor(.trailing)
        }
    }

    /// The full path, ready to copy: /Users/david/Downloads, not ~/Downloads.
    private var fullPath: String { tab.url.isFileURL ? tab.url.path : tab.url.displayPath }

    private func startEditing() {
        text = fullPath
        // All of it selected, so ⌘C copies the path and typing replaces it.
        selection = TextSelection(range: text.startIndex..<text.endIndex)
        invalid = false
        editing = true
    }

    private func submit() {
        let raw = text.trimmingCharacters(in: .whitespaces)
        if let url = URL(string: raw), url.scheme?.lowercased() == "ftps" {
            // ftps:// is not an address Bamboo browses: the dialog makes it an FTP server with TLS.
            editing = false
            ConnectRequest.open(address: raw)
            return
        }
        if let url = URL(string: raw), url.isS3 || url.isFTP, let target = RemoteTarget(url) {
            editing = false
            // A saved S3 or FTP server opens at once; a new one needs its key or password and
            // settings, so the dialog asks.
            if url.password == nil, ServerStore.shared.servers.contains(where: { $0.remoteTarget?.key == target.key }) {
                tab.go(to: url.path.isEmpty ? target.url(path: "/") : url)
            } else {
                ConnectRequest.open(address: raw)
            }
            return
        }
        if let url = URL(string: raw), url.isSFTP, url.host != nil {
            // sftp:// opens right here; ssh asks for anything it needs.
            editing = false
            // No path means the account's home folder, written ~ like in a shell.
            tab.go(to: url.path.isEmpty || url.path == "/" && !raw.hasSuffix("/") ? RemoteTarget(url)!.url(path: "/~") : url)
            return
        }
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
        if let target = RemoteTarget(url) {
            // A server: its name first (as saved in the sidebar), then the folders on it.
            let saved = ServerStore.shared.servers.first { $0.remoteTarget?.key == target.key }
            var list = [CrumbPart(name: saved?.name ?? target.host, url: target.url(path: "/"), symbol: target.scheme == "s3" ? "cloud" : target.scheme == "ftp" ? "network" : "server.rack")]
            var path = ""
            for part in url.path.split(separator: "/") {
                path += "/" + part
                list.append(CrumbPart(name: String(part), url: target.url(path: path)))
            }
            return list
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        var list: [CrumbPart] = []
        var current = url.standardizedFileURL
        while true {
            if let drive = CloudDrives.shared.drive(at: current) {
                // A cloud drive starts the path with its own name, like a disk:
                // "iCloud Drive › Documents", not "Mobile Documents › com~apple~CloudDocs › Documents".
                list.insert(CrumbPart(name: drive.name, url: current, symbol: "icloud.fill"), at: 0)
                break
            }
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
                // Every step shows its name, home too ("house david › Downloads"), so the path reads
                // the same as on disk. (A bare house for home looked like the path was cut short.)
                Text(part.name).lineLimit(1)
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
            Image(systemName: "arrow.up.arrow.down").font(.system(size: HeaderBar<EmptyView>.iconSize, weight: .regular))
                .headerSlot()
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help(tab.sortOrder.ascending
              ? String(localized: "Sorting: \(tab.sortOrder.key.title), ascending", comment: "Tooltip; the placeholder is a sort key such as Name or Size.")
              : String(localized: "Sorting: \(tab.sortOrder.key.title), descending", comment: "Tooltip; the placeholder is a sort key such as Name or Size."))
    }

    private var keys: [SortKey] {
        if case .recents = VirtualLocation(tab.url) { return SortKey.allCases }
        return SortKey.folderKeys
    }
}

private struct StatusLine: View {
    @ObservedObject var tab: TabModel
    /// Read off the main thread: asking a network share for its free space waits for the server.
    @State private var freeSpace: String?

    var body: some View {
        HStack {
            Text(summary).font(.caption).foregroundStyle(.secondary)
            Spacer()
            if tab.isLoading { ProgressView().controlSize(.mini) }
            if let free = freeSpace { Text(free).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        // Again when the folder changes or its contents do (a copy took space).
        .task(id: "\(tab.url.absoluteString)|\(tab.items.count)") {
            let url = tab.url
            freeSpace = await Task.detached(priority: .utility) { Self.freeSpace(at: url) }.value
        }
    }

    private var summary: String {
        let count = tab.items.count
        let sel = tab.selectedItems
        if sel.isEmpty { return String(localized: "\(count) items", comment: "Status line: the number of items in the folder.") }
        let bytes = sel.compactMap(\.size).reduce(0, +)
        if bytes > 0 {
            let size = Format.size.string(fromByteCount: bytes)
            return String(localized: "\(sel.count) of \(count) selected, \(size)", comment: "Status line: selected items, all items in the folder, total size of the selection.")
        }
        return String(localized: "\(sel.count) of \(count) selected", comment: "Status line: selected items, all items in the folder.")
    }

    private nonisolated static func freeSpace(at url: URL) -> String? {
        guard url.isFileURL, let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]) else { return nil }
        // Network shares report 0 for "important usage"; fall back to the plain figure.
        let important = v.volumeAvailableCapacityForImportantUsage ?? 0
        let free = important > 0 ? important : v.volumeAvailableCapacity.map(Int64.init)
        return free.map { String(localized: "\(Format.size.string(fromByteCount: $0)) free", comment: "Free space on the disk, e.g. 12 GB free.") }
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

/// Back, forward and up for the window header (one pane).
struct HeaderNavButtons: View {
    @ObservedObject var tab: TabModel
    var showForward = true

    var body: some View {
        HStack(spacing: 2) {
            Button { tab.goBack() } label: { Label("Back", systemImage: "chevron.left") }
                .disabled(!tab.canGoBack).help("Back (⌘[)")
            if showForward {
                Button { tab.goForward() } label: { Label("Forward", systemImage: "chevron.right") }
                    .disabled(!tab.canGoForward).help("Forward (⌘])")
            }
            Button { tab.goUp() } label: { Label("Up", systemImage: "arrow.up") }
                .disabled(!tab.canGoUp).help("Enclosing folder (⌘↑ or ⌫)")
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
        case (.details, true): return String(localized: "Details view (⌘1)")
        case (.icons, true): return String(localized: "Icons view (⌘2)")
        case (.details, false): return String(localized: "Switch to details view (⌘1)")
        case (.icons, false): return String(localized: "Switch to icons view (⌘2)")
        }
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
    /// Height of every capsule in the header.
    static var height: CGFloat { 32 }
    /// Point size of every header icon.
    static var iconSize: CGFloat { 13 }

    var body: some View {
        HStack(spacing: Self.gap) {
            HeaderNavButtons(tab: tab)
                .headerCapsule()
            PathBar(tab: tab, inToolbar: true)
                .clipShape(Capsule())
                .glassEffect(.regular, in: Capsule())
            HeaderViewControls(tab: tab, newTab: newTab)
                .headerCapsule()
            // The actions bring their own capsules (the chosen buttons, then the ≡ menu).
            actions()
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

/// The path bar while searching: a field, results as you type, Esc or ✕ goes back to the folder.
struct SearchField: View {
    @ObservedObject var tab: TabModel
    @State private var text: String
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
                .onSubmit { tab.runSearch(text) }
                .onExitCommand { tab.endSearch() }
            if tab.isLoading && tab.isSearch { ProgressView().controlSize(.mini) }
            Button { tab.endSearch() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                .buttonStyle(.plain)
                .help("End the search (Esc)")
        }
        .onAppear { DispatchQueue.main.async { focused = true } }
        .onReceive(NotificationCenter.default.publisher(for: .focusSearch)) { note in
            if (note.object as? TabModel) === tab { focused = true }
        }
        // Results follow the typing after a short pause.
        .task(id: text) {
            guard tab.searchText != text else { return }
            tab.searchText = text
            try? await Task.sleep(for: .milliseconds(350))
            if !Task.isCancelled, tab.searchText != nil { tab.runSearch(text) }
        }
    }

    private var prompt: String {
        String(localized: "Search in \(tab.searchScope?.displayName ?? tab.url.displayName)", comment: "Search field placeholder; the placeholder is a folder name.")
    }
}
