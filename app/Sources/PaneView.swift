import AppKit
import SwiftUI

/// One pane: tab strip, navigation bar with the path, and the file list.
struct PaneView: View {
    @ObservedObject var pane: PaneModel
    @ObservedObject var window: WindowModel
    let isActive: Bool

    var body: some View {
        VStack(spacing: 0) {
            // The tab bar appears from the second tab on; with one tab the + sits in the window
            // header. With two panes both show it as soon as one of them has a second tab, so their
            // files start at the same height.
            if pane.tabs.count > 1 || window.dualPane && window.panes.contains(where: { $0.tabs.count > 1 }) {
                TabStrip(pane: pane, window: window)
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

    /// A list without items: a search, a tag and Recents are no folders (#20).
    private var emptyText: Text {
        switch VirtualLocation(tab.url) {
        case .search: return Text("Nothing found")
        case .tag: return Text("No files have this tag")
        case .recents: return Text("No recent files")
        case nil: return Text("Empty folder")
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                switch tab.shownMode {
                case .details: DetailsView(tab: tab, window: window, pane: pane)
                case .icons: IconsView(tab: tab, window: window, pane: pane)
                case .list: IconsView(tab: tab, window: window, pane: pane, isList: true)
                case .columns: ColumnsView(tab: tab, window: window, pane: pane)
                }
                if tab.shownMode == .columns {
                    // Every column says it for itself.
                    EmptyView()
                } else if tab.error != nil, TrashStore.shared.contains(tab.url) {
                    ContentUnavailableView {
                        Label("Bamboo Files cannot read the Trash", systemImage: "trash")
                    } description: {
                        Text("macOS lets only apps with Full Disk Access look inside the Trash. Turn it on for Bamboo Files, then reopen the Trash.")
                    } actions: {
                        Button("Open Full Disk Access Settings") { TrashStore.openFullDiskAccessSettings() }
                    }
                } else if let error = tab.error, tab.refusedByMacOS {
                    ContentUnavailableView {
                        Label("macOS does not let Bamboo Files open this folder", systemImage: "lock")
                    } description: {
                        Text(verbatim: error + "\n" + String(localized: "Full Disk Access opens it. Turn it on for Bamboo Files, then reload the folder (⌘R)."))
                    } actions: {
                        Button("Open Full Disk Access Settings") { TrashStore.openFullDiskAccessSettings() }
                    }
                } else if let error = tab.error {
                    ContentUnavailableView("Cannot open this folder", systemImage: "exclamationmark.triangle",
                                           description: Text(error))
                } else if tab.isLoading && tab.items.isEmpty {
                    ProgressView().controlSize(.small)
                } else if tab.items.isEmpty {
                    if tab.isServerSearch, !(tab.searchText ?? "").isEmpty {
                        Text("No match in this folder").foregroundStyle(.secondary)
                    } else {
                        emptyText.foregroundStyle(.secondary)
                    }
                }
            }
            if tab.isServerSearch {
                Divider()
                ServerSearchBar(tab: tab, search: tab.serverSearch)
            }
            Divider()
            StatusLine(tab: tab)
        }
        .task(id: tab.id) {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled, NSApp.occlusionState.contains(.visible) { await tab.refreshVisible() }
            }
        }
    }
}

/// Under the list while a folder on a server is searched: the progress, Cancel, and after an
/// incomplete search the reason and Continue.
private struct ServerSearchBar: View {
    @ObservedObject var tab: TabModel
    @ObservedObject var search: ServerSearch

    var body: some View {
        if case .idle = search.phase {
            EmptyView()
        } else {
            HStack(spacing: 8) {
                if search.isRunning { ProgressView().controlSize(.mini) }
                Text(search.statusText(shown: tab.shownFinds))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    // The whole line, wrapped: a narrow pane used to cut it ("Found 0 -…").
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                    .textSelection(.enabled)
                Spacer(minLength: 0)
                if case .running = search.phase {
                    Button("Cancel") { search.cancel() }.controlSize(.small)
                }
                if search.canContinue {
                    Button("Continue") { search.continueSearch() }.controlSize(.small)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            // How the search ended (done, cancelled, incomplete) is said aloud, as the checksum is.
            .onChange(of: search.isRunning) { was, running in
                if was, !running { AccessibilityNotification.Announcement(search.statusText(shown: tab.shownFinds)).post() }
            }
        }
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
            // A fresh address: the read keeps a lock on the address it asks about for as long as the volume
            // stays silent, and the tab's own address is used on the main thread (#101).
            let asked = url.isFileURL ? URL(fileURLWithPath: url.path, isDirectory: true) : url
            let free = try? await VolumeGate.shared.run(on: asked, qos: .utility) { Self.freeSpace(at: asked) }
            guard !Task.isCancelled else { return }
            freeSpace = free ?? nil
        }
    }

    private var summary: String {
        let count = tab.items.count
        let sel = tab.selectedItems
        if sel.isEmpty { return String(localized: "\(count) items", comment: "Status line: the number of items in the folder.") }
        let bytes = sel.compactMap(\.size).reduce(Int64(0), { $0.addingCapped($1) })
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
        return free.map { String(localized: "\(ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)) free", comment: "Free space on the disk, e.g. 12 GB free.") }
    }
}
