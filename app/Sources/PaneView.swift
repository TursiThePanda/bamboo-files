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
                if let error = tab.error {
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
            Picker("View", selection: Binding(get: { tab.viewMode }, set: { tab.setViewMode($0) })) {
                ForEach(ViewMode.allCases) { mode in
                    Image(systemName: mode.symbol).help(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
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

    private var crumbs: some View {
        let parts = components(of: tab.url)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                    if index > 0 { Image(systemName: "chevron.compact.right").foregroundStyle(.tertiary) }
                    Button(part.name) { tab.go(to: part.url) }
                        .buttonStyle(.borderless)
                        .foregroundStyle(index == parts.count - 1 ? .primary : .secondary)
                        .lineLimit(1)
                        .dropDestination(for: URL.self) { urls, _ in
                            FileQueue.shared.copyOrMove(urls, to: part.url)
                            return true
                        }
                }
            }
        }
        // Keep the current folder in view when the path is longer than the bar.
        .defaultScrollAnchor(.trailing)
        .contentShape(Rectangle())
        .onTapGesture(perform: startEditing)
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

    private func components(of url: URL) -> [(name: String, url: URL)] {
        var list: [(String, URL)] = []
        var current = url.standardizedFileURL
        while true {
            list.insert((current.path == "/" ? current.displayName : current.lastPathComponent, current), at: 0)
            // Stop at a volume root so /Volumes/home shows as "home", not "Macintosh HD › Volumes › home".
            if current.path == "/" || current.volumeURL?.standardizedFileURL == current { break }
            current = current.deletingLastPathComponent()
        }
        return list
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
