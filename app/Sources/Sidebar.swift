import AppKit
import Quartz
import SwiftUI

/// Favourites, this Mac's disks, and network servers.
struct Sidebar: View {
    @ObservedObject var window: WindowModel
    @ObservedObject private var favorites = FavoritesStore.shared
    @ObservedObject private var volumes = VolumesStore.shared
    @ObservedObject private var servers = ServerStore.shared

    var body: some View {
        List {
            Section("Favourites") {
                ForEach(favorites.items) { fav in
                    row(fav.name, icon: NSWorkspace.shared.icon(forFile: fav.path))
                        .onTapGesture { openFavorite(fav) }
                        .contextMenu {
                            Button("Open in New Tab") { window.activePane.newTab(fav.url) }
                            Button("Rename…") {
                                if let name = Alerts.ask("Rename favourite", value: fav.name, button: "Rename") {
                                    favorites.rename(fav.id, to: name)
                                }
                            }
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([fav.url]) }
                            Divider()
                            Button("Remove from Favourites") { favorites.remove(fav.id) }
                        }
                        .dropDestination(for: URL.self) { urls, _ in
                            FileQueue.shared.copyOrMove(urls, to: fav.url)
                            return true
                        }
                }
                .onMove { favorites.items.move(fromOffsets: $0, toOffset: $1) }
                .onInsert(of: [.fileURL]) { index, providers in addFavorites(providers, at: index) }
            }

            Section("This Mac") {
                ForEach(volumes.local) { vol in
                    HStack {
                        row(vol.name, icon: NSWorkspace.shared.icon(forFile: vol.url.path))
                        if vol.isEjectable { ejectButton(vol.url) }
                    }
                    .onTapGesture { window.open(vol.url) }
                    .contextMenu {
                        Button("Open in New Tab") { window.activePane.newTab(vol.url) }
                        if vol.isEjectable { Button("Eject") { volumes.eject(vol.url) } }
                    }
                }
            }

            Section {
                ForEach(servers.servers) { server in
                    ServerRow(server: server, state: servers.state(server))
                        .onTapGesture { openServer(server) }
                        .contextMenu {
                            Button("Connect and Open") { openServer(server) }
                            Button("Open in New Tab") { openServer(server, newTab: true) }
                            if servers.state(server).mountURL != nil {
                                Button("Disconnect") { servers.disconnect(server) }
                            }
                            Divider()
                            Button("Edit…") { window.editingServer = server; window.showConnectSheet = true }
                            Button("Remove") { servers.remove(server) }
                        }
                }
                // Network volumes mounted elsewhere (Finder, another app) that are not saved servers.
                ForEach(volumes.network.filter { vol in !servers.servers.contains { $0.matches(vol.remoteURL) } }) { vol in
                    HStack {
                        row(vol.name, icon: NSWorkspace.shared.icon(forFile: vol.url.path))
                        ejectButton(vol.url)
                    }
                    .onTapGesture { window.open(vol.url) }
                    .contextMenu {
                        Button("Save as Server…") { saveAsServer(vol) }
                        Button("Disconnect") { volumes.eject(vol.url) }
                    }
                }
            } header: {
                HStack {
                    Text("Servers")
                    Spacer()
                    Button { window.editingServer = nil; window.showConnectSheet = true } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.borderless)
                    .help("Connect to a network folder (⌘K)")
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func row(_ title: String, icon: NSImage) -> some View {
        Label { Text(title).lineLimit(1) } icon: { Image(nsImage: icon).resizable().frame(width: 16, height: 16) }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
    }

    private func ejectButton(_ url: URL) -> some View {
        Button { volumes.eject(url) } label: { Image(systemName: "eject.fill").font(.caption) }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Eject")
    }

    private func openFavorite(_ fav: Favorite) {
        if FileManager.default.fileExists(atPath: fav.path) {
            window.open(fav.url)
            return
        }
        // A favourite on a share that is not mounted: mount the share first.
        if let server = servers.servers.first(where: { fav.path.hasPrefix(expectedMountPrefix($0)) }) {
            Task {
                if await servers.connect(server) != nil, FileManager.default.fileExists(atPath: fav.path) {
                    window.open(fav.url)
                }
            }
        } else {
            Alerts.error("“\(fav.name)” is not available", detail: "\(fav.path) does not exist or its disk is not connected.")
        }
    }

    /// Where macOS usually mounts a share: /Volumes/<share>.
    private func expectedMountPrefix(_ server: Server) -> String {
        let shareName = server.share.split(separator: "/").first.map(String.init) ?? server.share
        return "/Volumes/" + shareName
    }

    private func openServer(_ server: Server, newTab: Bool = false) {
        Task {
            guard let url = await servers.connect(server) else { return }
            if newTab { window.activePane.newTab(url) } else { window.open(url) }
        }
    }

    private func saveAsServer(_ vol: VolumesStore.Volume) {
        guard let remote = vol.remoteURL, let scheme = remote.scheme?.lowercased() else { return }
        let proto: NetProtocol = scheme == "nfs" ? .nfs : (scheme.hasPrefix("http") ? .webdav : .smb)
        let host = remote.port.map { "\(remote.host ?? ""):\($0)" } ?? (remote.host ?? "")
        let server = Server(name: vol.name, proto: proto, host: host,
                            share: String(remote.path.drop(while: { $0 == "/" })), user: remote.user ?? "")
        window.editingServer = server
        window.showConnectSheet = true
    }

    private func addFavorites(_ providers: [NSItemProvider], at index: Int) {
        for provider in providers {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    var isDir: ObjCBool = false
                    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return }
                    favorites.add(url)
                    if let last = favorites.items.indices.last, index < last {
                        favorites.items.move(fromOffsets: [last], toOffset: index)
                    }
                }
            }
        }
    }
}

private struct ServerRow: View {
    let server: Server
    let state: ServerState

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: server.proto == .webdav ? "globe" : "server.rack")
                .frame(width: 16)
                .foregroundStyle(.secondary)
            Text(server.name).lineLimit(1)
            Spacer()
            switch state {
            case .connecting: ProgressView().controlSize(.mini)
            case .mounted: Circle().fill(.green).frame(width: 7, height: 7).help("Connected")
            case .failed(let message): Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow).help(message)
            case .disconnected: Circle().stroke(.secondary).frame(width: 7, height: 7).help("Not connected")
            }
        }
        .contentShape(Rectangle())
        .help(server.displayAddress)
    }
}

/// The preview pane on the right, like Windows Explorer's (⌥⌘P).
struct PreviewPane: View {
    @ObservedObject var tab: TabModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let item = tab.selectedItems.first {
                QLPreview(url: item.url)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).font(.headline).lineLimit(2)
                    Text(item.kind).foregroundStyle(.secondary)
                    if let size = item.size { Text(Format.size.string(fromByteCount: size)).foregroundStyle(.secondary) }
                    if let date = item.modified { Text("Modified \(Format.date.string(from: date))").foregroundStyle(.secondary) }
                }
                .font(.callout)
                .padding([.horizontal, .bottom], 10)
            } else {
                Text("Select a file to see a preview")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 220, idealWidth: 300)
    }
}

private struct QLPreview: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .compact)!
        view.autostarts = true
        view.shouldCloseWithWindow = false
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {
        if (view.previewItem as? URL) != url { view.previewItem = url as NSURL }
    }
}
