import AppKit
import SwiftUI

/// One pane: tab strip, navigation bar with the path, and the file list.
struct PaneView: View {
    @ObservedObject var pane: PaneModel
    @ObservedObject var window: WindowModel
    let isActive: Bool

    var body: some View {
        VStack(spacing: 0) {
            if pane.tabs.count > 1 || window.dualPane {
                TabStrip(pane: pane, window: window, isActive: isActive)
            }
            TabContent(tab: pane.activeTab, pane: pane, window: window)
                .id(pane.activeTabID)
        }
        .overlay(alignment: .top) {
            if window.dualPane {
                Rectangle().fill(isActive ? Color.accentColor : .clear).frame(height: 2)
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
            NavigationBar(tab: tab)
            Divider()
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

private struct TabStrip: View {
    @ObservedObject var pane: PaneModel
    @ObservedObject var window: WindowModel
    let isActive: Bool

    var body: some View {
        HStack(spacing: 2) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(pane.tabs) { tab in
                        TabButton(tab: tab, active: tab.id == pane.activeTabID, canClose: pane.tabs.count > 1,
                                  select: { pane.activeTabID = tab.id; window.focus(pane) },
                                  close: { pane.closeTab(tab.id) })
                    }
                }
            }
            Button { pane.newTab(); window.focus(pane) } label: { Image(systemName: "plus") }
                .buttonStyle(.borderless)
                .help("New tab (⌘T)")
                .padding(.horizontal, 6)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(.bar)
    }
}

private struct TabButton: View {
    @ObservedObject var tab: TabModel
    let active: Bool
    let canClose: Bool
    let select: () -> Void
    let close: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 4) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: tab.url.path))
                .resizable().frame(width: 14, height: 14)
            Text(tab.title).lineLimit(1).font(.callout)
            if canClose {
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                    .buttonStyle(.borderless)
                    .opacity(hover || active ? 1 : 0)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .frame(minWidth: 90, maxWidth: 200)
        .background(active ? Color(nsColor: .controlBackgroundColor) : (hover ? Color.secondary.opacity(0.1) : .clear),
                    in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(perform: select)
        .help(tab.url.path)
    }
}

/// Back, forward, up, the path, and the view switch.
private struct NavigationBar: View {
    @ObservedObject var tab: TabModel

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
        .padding(.horizontal, 8)
        .frame(height: 26)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .textBackgroundColor).opacity(editing ? 1 : 0.6), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(invalid ? Color.red : Color.secondary.opacity(0.25)))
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
                HStack(spacing: 2) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                        if index > 0 {
                            Image(systemName: "chevron.compact.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        Crumb(part: part, isCurrent: index == parts.count - 1) { tab.go(to: part.url) }
                    }
                    Spacer(minLength: 24)
                }
                .padding(.horizontal, 2)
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
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(isCurrent ? Color.accentColor.opacity(0.25) : (hover ? Color.secondary.opacity(0.18) : .clear))
            )
            .foregroundStyle(isCurrent ? Color.primary : Color.secondary)
            .fontWeight(isCurrent ? .semibold : .regular)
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
}

/// "Sort by" for every view: the key and the direction.
private struct SortMenu: View {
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
            Image(systemName: "arrow.up.arrow.down")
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
private struct ViewModeControl: NSViewRepresentable {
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
