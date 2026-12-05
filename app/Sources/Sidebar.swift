import AppKit
import Quartz
import SwiftUI
import UniformTypeIdentifiers

/// Favourites, this Mac's disks, and network servers.
struct Sidebar: View {
    @ObservedObject var window: WindowModel
    @ObservedObject private var favorites = FavoritesStore.shared
    @ObservedObject private var volumes = VolumesStore.shared
    @ObservedObject private var servers = ServerStore.shared
    @ObservedObject private var trash = TrashStore.shared
    @ObservedObject private var clouds = CloudDrives.shared
    @ObservedObject private var tags = TagStore.shared
    @ObservedObject private var network = NetworkBrowser.shared
    @ObservedObject private var phones = PhoneDetector.shared
    @ObservedObject private var names = SidebarNames.shared
    @ObservedObject private var settings = Settings.shared
    /// The row being renamed in place ("favorite:<id>", "server:<id>", "host:<name>", "volume:<address>").
    @State private var renaming: String?
    @State private var draft = ""
    @FocusState private var renameFocused: Bool

    var body: some View {
        List {
            if settings.shows(.favourites) {
            Section("Favourites") {
                if settings.shows(.recents) {
                    symbolRow(String(localized: "Recents"), symbol: "clock")
                        .sidebarHover()
                        .onTapGesture { window.open(VirtualLocation.recents.url) }
                        .contextMenu { Button("Open in New Tab") { window.activePane.newTab(VirtualLocation.recents.url) } }
                }
                ForEach(favorites.items) { fav in
                    row(fav.name, icon: favoriteIcon(fav.path),
                        rename: "favorite:\(fav.id)") { favorites.rename(fav.id, to: $0) }
                        .sidebarHover()
                        .onTapGesture { openFavorite(fav) }
                        .contextMenu {
                            Button("Open in New Tab") { window.activePane.newTab(fav.url) }
                            Button("Rename") { startRename("favorite:\(fav.id)", fav.name) }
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
            }

            if settings.shows(.thisMac) {
            Section("This Mac") {
                ForEach(volumes.local) { vol in
                    HStack {
                        if vol.isPhone {
                            symbolRow(vol.name, symbol: "smartphone")
                        } else {
                            row(vol.name, icon: NSWorkspace.shared.icon(forFile: vol.url.path))
                        }
                        if vol.isEjectable || vol.isPhone { ejectButton(vol.url) }
                    }
                    .sidebarHover()
                    .onTapGesture { window.open(vol.url) }
                    .contextMenu {
                        Button("Open in New Tab") { window.activePane.newTab(vol.url) }
                        if vol.isEjectable || vol.isPhone { Button("Eject") { volumes.eject(vol.url) } }
                        if vol.isPhone {
                            Divider()
                            Button("Show Unsent Files") { window.open(Phones.unsentFolder) }
                                .disabled(Phones.unsentCount == 0)
                        }
                    }
                    .dropDestination(for: URL.self) { urls, _ in
                        FileQueue.shared.copyOrMove(urls, to: vol.url)
                        return true
                    }
                }
                // Phones plugged in for File transfer that no volume shows yet.
                ForEach(unmountedPhones, id: \.self) { name in
                    symbolRow(name, symbol: "smartphone")
                        .foregroundStyle(.secondary)
                        .sidebarHover()
                        .onTapGesture { PhoneDetector.explain(name) }
                        .help("\(name) is plugged in but not open. Click to see why.")
                }
                row(String(localized: "Trash"), icon: trash.icon)
                    .sidebarHover()
                    .onTapGesture { window.open(trash.url) }
                    .contextMenu {
                        Button("Open") { window.open(trash.url) }
                        Divider()
                        Button("Empty Trash…") { trash.empty() }.disabled(trash.isEmpty)
                    }
                    .dropDestination(for: URL.self) { urls, _ in
                        FileQueue.trash(urls)
                        return true
                    }
            }
            }

            if settings.shows(.cloud), !clouds.drives.isEmpty {
            Section("Cloud") {
                ForEach(clouds.drives) { drive in
                    row(drive.name, icon: drive.icon)
                        .sidebarHover()
                        .onTapGesture { window.open(drive.url) }
                        .contextMenu {
                            Button("Open in New Tab") { window.activePane.newTab(drive.url) }
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([drive.url]) }
                        }
                        .dropDestination(for: URL.self) { urls, _ in
                            FileQueue.shared.copyOrMove(urls, to: drive.url)
                            return true
                        }
                }
            }
            }

            if settings.shows(.remote) {
            Section {
                ForEach(servers.servers) { server in
                    ServerRow(server: server, state: servers.state(server)) {
                        editableName(server.name, key: "server:\(server.id)") { name in
                            var renamed = server
                            renamed.name = name
                            if !name.isEmpty { servers.add(renamed, password: nil) }
                        }
                    }
                        .sidebarHover()
                        .onTapGesture { openServer(server) }
                        .contextMenu {
                            Button("Connect and Open") { openServer(server) }
                            Button("Open in New Tab") { openServer(server, newTab: true) }
                            if servers.state(server).mountURL != nil {
                                Button("Disconnect") { servers.disconnect(server) }
                            }
                            Divider()
                            Button("Rename") { startRename("server:\(server.id)", server.name) }
                            Button("Edit…") { window.editingServer = server; window.showConnectSheet = true }
                            Button("Remove") { servers.remove(server) }
                        }
                }
                // Network volumes mounted elsewhere (Finder, another app) that are not saved servers.
                ForEach(volumes.network.filter { vol in !servers.servers.contains { $0.matches(vol.remoteURL) } }) { vol in
                    HStack(spacing: 6) {
                        let key = "volume:\(vol.remoteURL?.absoluteString ?? vol.url.path)"
                        // A symbol, not the volume's own icon: reading that touches the share.
                        symbolRow(names.name(key, default: vol.name), symbol: "externaldrive.connected.to.line.below",
                                  rename: key) { names.set(key, $0) }
                        if let kind = vol.protocolName { ProtocolBadge(text: kind) }
                        ejectButton(vol.url).frame(width: ProtocolBadge.statusWidth)
                    }
                    .sidebarHover()
                    .onTapGesture { window.open(vol.url) }
                    .contextMenu {
                        Button("Rename") {
                            let key = "volume:\(vol.remoteURL?.absoluteString ?? vol.url.path)"
                            startRename(key, names.name(key, default: vol.name))
                        }
                        Button("Save as Server…") { saveAsServer(vol) }
                        Button("Disconnect") { volumes.eject(vol.url) }
                    }
                }
                // Servers announced on the local network that are not saved yet.
                ForEach(network.hosts.filter { host in !servers.servers.contains { $0.isHost(host.name) } }) { host in
                        HStack(spacing: 6) {
                            symbolRow(names.name("host:\(host.name)", default: host.name),
                                      symbol: host.protocols.contains(.smb) ? "desktopcomputer" : "server.rack",
                                      rename: "host:\(host.name)") { names.set("host:\(host.name)", $0) }
                            ForEach(host.protocols.map(\.title).sorted(), id: \.self) { ProtocolBadge(text: $0) }
                            // Empty status column, so the badges line up with the saved servers above.
                            Color.clear.frame(width: ProtocolBadge.statusWidth, height: 1)
                        }
                        .contentShape(Rectangle())
                            .help(host.protocols.map(\.title).sorted().joined(separator: ", "))
                            .sidebarHover()
                            .onTapGesture { connectHost(host) }
                            .contextMenu {
                                Button("Connect…") { connectHost(host) }
                                Button("Rename") { startRename("host:\(host.name)", names.name("host:\(host.name)", default: host.name)) }
                            }
                }
            } header: {
                HStack {
                    Text("Remote")
                    Spacer()
                    Button { window.editingServer = nil; window.showConnectSheet = true } label: {
                        Image(systemName: "plus").font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                    // Same column as the eject buttons in the rows below.
                    .frame(width: ProtocolBadge.statusWidth)
                    .padding(.trailing, 14)
                    .help("Add a server: SMB, NFS, WebDAV, SFTP (⌘K)")
                }
            }
            }

            if settings.shows(.tags) {
            Section("Tags") {
                ForEach(tags.tags) { tag in
                    Label {
                        Text(tag.name).lineLimit(1)
                    } icon: {
                        Circle()
                            .fill(tag.color.map { Color(nsColor: $0) } ?? .clear)
                            .overlay(Circle().stroke(Color.secondary, lineWidth: tag.color == nil ? 1 : 0))
                            .frame(width: 11, height: 11)
                            .frame(width: 20)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .sidebarHover()
                    .onTapGesture { window.open(VirtualLocation.tag(tag.name).url) }
                    .dropDestination(for: URL.self) { urls, _ in
                        TagStore.toggle(tag.name, on: urls.filter { !TagStore.tags(of: $0).contains(tag.name) })
                        return true
                    }
                    .contextMenu { TagMenu(tag: tag) }
                }
            }
            }
        }
        .onAppear { NetworkBrowser.shared.start() }
        .listStyle(.sidebar)
    }

    private func row(_ title: String, icon: NSImage, rename key: String? = nil,
                     commit: @escaping (String) -> Void = { _ in }) -> some View {
        Label { editableName(title, key: key, commit: commit) } icon: { Image(nsImage: icon).resizable().frame(width: 20, height: 20) }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
    }

    /// The row's name, or a text field while it is being renamed. Return saves, Esc cancels,
    /// clicking elsewhere saves.
    @ViewBuilder
    private func editableName(_ title: String, key: String?, commit: @escaping (String) -> Void) -> some View {
        if let key, renaming == key {
            TextField("", text: $draft)
                .textFieldStyle(.plain)
                .focused($renameFocused)
                .onAppear { DispatchQueue.main.async { renameFocused = true } }
                .onSubmit { finishRename(key, commit) }
                .onExitCommand { renaming = nil }
                .onChange(of: renameFocused) { _, now in if !now { finishRename(key, commit) } }
        } else {
            Text(title).lineLimit(1)
        }
    }

    private func startRename(_ key: String, _ current: String) {
        draft = current
        renaming = key
    }

    private func finishRename(_ key: String, _ commit: (String) -> Void) {
        guard renaming == key else { return }
        renaming = nil
        commit(draft.trimmingCharacters(in: .whitespaces))
    }

    private func symbolRow(_ title: String, symbol: String, rename key: String? = nil,
                           commit: @escaping (String) -> Void = { _ in }) -> some View {
        Label { editableName(title, key: key, commit: commit) } icon: { Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(.secondary).frame(width: 20) }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
    }

    private func connectHost(_ host: NetworkBrowser.Host) {
        Task { if let url = await network.connect(host) { window.open(url) } }
    }

    /// Plugged-in phones without a volume: matched by name (Droidmount names the volume after
    /// the phone), and never more than are plugged in minus the phone volumes.
    private var unmountedPhones: [String] {
        let mounted = volumes.local.filter(\.isPhone)
        var names = mounted.map(\.name)
        var missing: [String] = []
        for name in phones.plugged {
            if let i = names.firstIndex(of: name) { names.remove(at: i) } else { missing.append(name) }
        }
        return Array(missing.prefix(max(0, phones.plugged.count - mounted.count)))
    }

    private func ejectButton(_ url: URL) -> some View {
        Button { volumes.eject(url) } label: { Image(systemName: "eject.fill").font(.caption) }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Eject “\(url.lastPathComponent)”")
    }

    /// A favourite on a network share gets the plain folder icon: the real one is read from the
    /// share, which blocks the sidebar while its server sleeps.
    private func favoriteIcon(_ path: String) -> NSImage {
        let onShare = volumes.network.contains { path == $0.url.path || path.hasPrefix($0.url.path + "/") }
        let unmounted = path.hasPrefix("/Volumes/") && !MountTable.isAvailable(path)
        return onShare || unmounted ? NSWorkspace.shared.icon(for: .folder) : NSWorkspace.shared.icon(forFile: path)
    }

    private func openFavorite(_ fav: Favorite) {
        // Asked without touching a network volume, which could block while its server sleeps.
        if MountTable.isAvailable(fav.path) {
            window.open(fav.url)
            return
        }
        // A favourite on a share that is not mounted: mount the share first.
        if let server = servers.servers.first(where: { fav.path.hasPrefix(expectedMountPrefix($0)) }) {
            Task {
                if await servers.connect(server) != nil, MountTable.isAvailable(fav.path) {
                    window.open(fav.url)
                }
            }
        } else {
            Alerts.error(String(localized: "“\(fav.name)” is not available", comment: "The placeholder is a favourite folder's name."),
                         detail: String(localized: "\(fav.path) does not exist or its disk is not connected.", comment: "The placeholder is a folder path."))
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

private struct ServerRow<Name: View>: View {
    let server: Server
    let state: ServerState
    @ViewBuilder let name: () -> Name

    var body: some View {
        HStack(spacing: 6) {
            // A Label like the other sidebar rows, so names start in the same column.
            Label { name() } icon: {
                Image(systemName: server.proto.symbol)
                    .font(.system(size: 15))
                    .frame(width: 20)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ProtocolBadge(text: server.proto.title)
            Group {
                switch state {
                case .connecting: ProgressView().controlSize(.mini)
                case .mounted: Circle().fill(.green).frame(width: 7, height: 7).help("Connected")
                case .failed(let message): Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow).help(message)
                case .disconnected: Circle().stroke(.secondary).frame(width: 7, height: 7).help("Not connected")
                }
            }
            .frame(width: ProtocolBadge.statusWidth)
        }
        .contentShape(Rectangle())
        .help(server.displayAddress)
    }
}

/// A small label with the protocol of a server or network volume (SMB, NFS, WebDAV...).
struct ProtocolBadge: View {
    let text: String
    /// Width of the column after the badges (connection dot, eject button), the same in every row.
    static let statusWidth: CGFloat = 16

    var body: some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.secondary.opacity(0.5), lineWidth: 0.5))
            .fixedSize()
    }
}

/// The preview pane on the right, like Windows Explorer's (⌥⌘P).
struct PreviewPane: View {
    @ObservedObject var tab: TabModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let item = tab.selectedItems.first {
                if item.url.isFileURL {
                    QLPreview(url: item.url)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    // A server file: its icon; Space shows the full preview after a download.
                    Image(nsImage: item.icon).resizable().aspectRatio(contentMode: .fit)
                        .frame(width: 128, height: 128)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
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

/// Right-click on a tag in the sidebar: rename, colour, delete.
struct TagMenu: View {
    let tag: TagStore.Tag

    var body: some View {
        Button("Rename “\(tag.name)”…") {
            if let name = Alerts.ask(String(localized: "Rename the tag “\(tag.name)”"), value: tag.name, button: String(localized: "Rename")) {
                TagStore.shared.rename(tag.name, to: name)
            }
        }
        Picker("Colour", selection: Binding(get: { tag.colorIndex }, set: { TagStore.shared.setColor($0, for: tag.name) })) {
            ForEach(TagStore.colorNames.indices, id: \.self) { i in
                if let color = TagStore.color(index: i) {
                    Label { Text(TagStore.colorTitles[i]) } icon: { Image(nsImage: TagDot.image(color)) }.tag(i)
                } else {
                    Text(TagStore.colorTitles[i]).tag(i)
                }
            }
        }
        Divider()
        Button("New Tag…") {
            if let name = Alerts.ask(String(localized: "New tag"), value: "", button: String(localized: "Add")) { TagStore.shared.add(name) }
        }
        Button("Delete Tag “\(tag.name)”…", role: .destructive) { TagStore.shared.delete(tag.name) }
    }
}

/// A sidebar row lights up under the pointer, like the buttons in the header, so it is clear
/// what a click would open.
private struct SidebarHover: ViewModifier {
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .background {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.primary.opacity(hovering ? 0.09 : 0))
                    .padding(.horizontal, -6)
                    .padding(.vertical, -2)
            }
    }
}

extension View {
    fileprivate func sidebarHover() -> some View { modifier(SidebarHover()) }
}
