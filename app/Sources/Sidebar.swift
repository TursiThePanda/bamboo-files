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
    @ObservedObject private var serverGroups = ServerGroupStore.shared
    @ObservedObject private var trash = TrashStore.shared
    @ObservedObject private var clouds = CloudDrives.shared
    @ObservedObject private var tags = TagStore.shared
    @ObservedObject private var searches = SavedSearchStore.shared
    @ObservedObject private var iconTint = IconTint.shared
    @ObservedObject private var network = NetworkBrowser.shared
    @ObservedObject private var phones = PhoneDetector.shared
    @ObservedObject private var names = SidebarNames.shared
    /// BAM-151: redraws the tooltips that carry a folder name when its real name arrives.
    @ObservedObject private var localNames = LocalNames.shared
    @ObservedObject private var settings = Settings.shared
    /// The row being renamed in place ("favorite:<id>", "search:<id>", "server:<id>", "host:<name>", "volume:<address>").
    @State private var renaming: String?
    @State private var draft = ""
    /// What saves the name being typed; set when its field appears.
    @State private var pendingCommit: ((String) -> Void)?
    @FocusState private var renameFocused: String?
    /// A row the arrow keys stopped on that would start a connection (a server that is not
    /// connected, a computer on the network, a phone). It is only selected; Return opens it.
    @State private var keyboardRow: Row?

    var body: some View {
        // A selectable list, as macOS sidebars are: the row of the folder the window shows is
        // selected, the arrow keys move through the rows, and choosing a row opens it.
        List(selection: Binding(get: { selectedRow }, set: { if let id = $0 { choose(id) } })) {
            if settings.shows(.favourites) {
            Section("Favourites", isExpanded: settings.expanded(.favourites)) {
                if settings.shows(.recents) {
                    symbolRow(String(localized: "Recents"), symbol: "clock")
                        .sidebarTag(Row.recents, tab: window.activeTab) { selectedRow }
                        .contextMenu { Button("Open in New Tab") { window.activePane.newTab(VirtualLocation.recents.url) } }
                }
                ForEach(favorites.items) { fav in
                    favoriteRow(fav)
                        // Where the folder is on disk: a renamed favourite does not say (BAM-40).
                        .help(fav.path)
                        .sidebarTag(Row.favorite(fav.id), tab: window.activeTab) { selectedRow }
                        .contextMenu {
                            Button("Open in New Tab") { window.activePane.newTab(fav.url) }
                            Button("Rename") { startRename("favorite:\(fav.id)", fav.name) }
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([fav.url]) }
                            if fav.url.isFileURL { Button("Show Space Map") { SpaceMapLauncher.show(fav.url) } }
                            Divider()
                            Button("Remove from Favourites") {
                                if renaming == "favorite:\(fav.id)" { renaming = nil }
                                favorites.remove(fav.id)
                            }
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
            Section("This Mac", isExpanded: settings.expanded(.thisMac)) {
                ForEach(volumes.local.filter { !$0.isPhone }) { vol in
                    HStack {
                        pathRow(vol.name, path: vol.url.path, themed: false, placeholder: NSWorkspace.shared.icon(for: .volume))
                        if vol.isEjectable { ejectButton(vol.url) }
                    }
                    .help(vol.url.path)
                    .sidebarTag(Row.folder(vol.url), tab: window.activeTab) { selectedRow }
                    .contextMenu {
                        Button("Open in New Tab") { window.activePane.newTab(vol.url) }
                        Button("Show Space Map") { SpaceMapLauncher.show(vol.url) }
                        if vol.isEjectable { Button("Eject") { volumes.eject(vol.url) } }
                    }
                    .dropDestination(for: URL.self) { urls, _ in
                        FileQueue.shared.copyOrMove(urls, to: vol.url)
                        return true
                    }
                }
                // Android phones, like USB sticks: the name, and an eject button while the
                // phone is open (as a disk, or browsed by Bamboo Files itself).
                ForEach(phoneRows) { item in
                    switch item {
                    case .disk(let vol):
                        HStack {
                            symbolRow(vol.name, symbol: "smartphone")
                            ejectButton(vol.url)
                        }
                        .help(vol.url.path)
                        .sidebarTag(Row.folder(vol.url), tab: window.activeTab) { selectedRow }
                        .contextMenu {
                            Button("Open in New Tab") { window.activePane.newTab(vol.url) }
                            Button("Eject") { volumes.eject(vol.url) }
                            Divider()
                            Button("Show Unsent Files") { window.open(Phones.unsentFolder) }
                                .disabled(Phones.unsentCount == 0)
                        }
                        .dropDestination(for: URL.self) { urls, _ in
                            FileQueue.shared.copyOrMove(urls, to: vol.url)
                            return true
                        }
                    case .waiting(let phone):
                        symbolRow(phone.name, symbol: "smartphone", tinted: false)
                            .foregroundStyle(.secondary)
                            .sidebarTag(Row.phone(phone.key), tab: window.activeTab) { selectedRow }
                            .help("\(phone.name) is opening as a disk. Click to see why it takes long, or to browse it here.")
                    case .browse(let phone):
                        HStack {
                            symbolRow(phone.name, symbol: "smartphone")
                            if phones.sessions.contains(phone.key) {
                                Button { closePhone(phone) } label: {
                                    Image(systemName: "eject.fill").font(.caption)
                                        .accessibilityLabel(String(localized: "Eject “\(phone.name)”"))
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.secondary)
                            }
                        }
                        .sidebarTag(Row.phone(phone.key), tab: window.activeTab) { selectedRow }
                        .contextMenu {
                            Button("Open in New Tab") { window.activePane.newTab(phone.rootURL) }
                            Button("Eject") { closePhone(phone) }.disabled(!phones.sessions.contains(phone.key))
                        }
                    }
                }
                row(String(localized: "Trash"), icon: trash.icon)
                    .help(trash.url.path)
                    .sidebarTag(Row.folder(trash.url), tab: window.activeTab) { selectedRow }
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
            Section("Cloud", isExpanded: settings.expanded(.cloud)) {
                ForEach(clouds.drives) { drive in
                    // The provider's own picture, as Finder shows it: iCloud's cloud symbol, the
                    // app icon of Google Drive, Dropbox... when installed, else a folder (BAM-40).
                    Group {
                        if drive.isICloud {
                            symbolRow(drive.name, symbol: "icloud")
                        } else {
                            if let appIcon = drive.appIcon {
                                row(drive.name, icon: appIcon)
                            } else {
                                pathRow(drive.name, path: drive.url.path, themed: true,
                                        placeholder: FolderIcon.themed(FileIcons.quick(name: "", isDirectory: true, isPackage: false)))
                            }
                        }
                    }
                        .help(drive.url.path)
                        .sidebarTag(Row.folder(drive.url), tab: window.activeTab) { selectedRow }
                        .contextMenu {
                            Button("Open in New Tab") { window.activePane.newTab(drive.url) }
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([drive.url]) }
                            Button("Show Space Map") { SpaceMapLauncher.show(drive.url) }
                        }
                        .dropDestination(for: URL.self) { urls, _ in
                            FileQueue.shared.copyOrMove(urls, to: drive.url)
                            return true
                        }
                }
            }
            }

            if settings.shows(.remote) {
                // Servers that are not saved: mounted elsewhere, or announced on the network (BAM-68).
                let unsavedVolumes = volumes.network.filter { vol in !servers.servers.contains { $0.matches(vol.remoteURL) } }
                let unsavedHosts = network.hosts.filter { host in !servers.servers.contains { $0.isHost(host.name) } }
            Section(isExpanded: settings.expanded(.remote)) {
                // Servers outside any group first, then shares that are not saved, then each group as a
                // sub-group. Its fold state is the group's own `collapsed`, the one Settings > Servers shows too.
                ForEach(servers.servers.filter { serverGroups.group($0.groupID) == nil }) { serverRow($0) }
                // Network volumes mounted elsewhere (Finder, another app) that are not saved servers: a
                // connected share is looked for here (David, 2026-12-28), so not under On This Network.
                ForEach(unsavedVolumes) { vol in
                    HStack(spacing: 6) {
                        let key = "volume:\(vol.remoteURL?.absoluteString ?? vol.url.path)"
                        // A symbol, not the volume's own icon: reading that touches the share.
                        symbolRow(names.name(key, default: vol.name), symbol: "externaldrive.connected.to.line.below",
                                  rename: key) { names.set(key, $0) }
                        if let kind = vol.protocolName { ProtocolBadge(text: kind) }
                        ejectButton(vol.url).frame(width: ProtocolBadge.statusWidth)
                    }
                    // The full name, which may be cut short, the protocol (BAM-40), and that the row
                    // goes away when it is disconnected unless it is added to the servers.
                    .help([names.name("volume:\(vol.remoteURL?.absoluteString ?? vol.url.path)", default: vol.name),
                           vol.protocolName, Self.mountedNote].compactMap { $0 }.joined(separator: "\n"))
                    .sidebarTag(Row.folder(vol.url), tab: window.activeTab) { selectedRow }
                    .contextMenu {
                        Button("Rename") {
                            let key = "volume:\(vol.remoteURL?.absoluteString ?? vol.url.path)"
                            startRename(key, names.name(key, default: vol.name))
                        }
                        Button("Add to Servers…") { saveAsServer(vol) }
                        Button("Disconnect") { volumes.eject(vol.url) }
                    }
                }
                ForEach(serverGroups.groups) { group in
                    let members = servers.servers.filter { $0.groupID == group.id }
                    groupRow(group)
                    if !group.collapsed {
                        // Plain rows, indented by hand. A DisclosureGroup in this List made the outline
                        // view indent every row of every section by the arrow's width (BAM-123).
                        ForEach(members) { serverRow($0).padding(.leading, 28) }
                    }
                }
            } header: {
                HStack(spacing: 4) {
                    Text("Servers")
                    AddServerButton { window.connect() }
                    Spacer(minLength: 0)
                }
            }

            // Computers found on the network that are not saved: a section of their own, folded by itself,
            // so its heading is a real section header with the same margin, font and colour (BAM-130).
            // A nested Section would draw the heading as an ordinary first level row.
            if !unsavedHosts.isEmpty {
            Section("On This Network", isExpanded: settings.expanded(Settings.networkSection)) {
                // Servers announced on the local network that are not saved yet.
                ForEach(unsavedHosts) { host in
                        let title = names.name("host:\(host.name)", default: host.name)
                        let offered = host.ordered.map(\.title)
                        HStack(spacing: 6) {
                            symbolRow(title, symbol: host.protocols.contains(.smb) ? "desktopcomputer" : "server.rack",
                                      rename: "host:\(host.name)") { names.set("host:\(host.name)", $0) }
                            // One badge, the protocol a click connects with, and "+N" for the rest:
                            // four badges left no room for the name (BAM-40). The tooltip has them all.
                            if let first = offered.first { ProtocolBadge(text: first) }
                            if offered.count > 1 { ProtocolBadge(text: "+\(offered.count - 1)") }
                            // Empty status column, so the badges line up with the saved servers above.
                            Color.clear.frame(width: ProtocolBadge.statusWidth, height: 1)
                        }
                        .contentShape(Rectangle())
                            // The full name (it may be cut short) and every protocol the computer offers.
                            // A String, not a literal: a literal would become a key in the string catalog.
                            .help(title + "\n" + offered.joined(separator: ", ") + "\n" + Self.unsavedNote)
                            .sidebarTag(Row.host(host.name), tab: window.activeTab) { selectedRow }
                            .contextMenu {
                                Button("Connect…") { connectHost(host) }
                                Button("Add to Servers…") { saveAsServer(host) }
                                Button("Rename") { startRename("host:\(host.name)", names.name("host:\(host.name)", default: host.name)) }
                            }
                }
            }
            }
            }

            if settings.shows(.tags) {
            Section("Tags", isExpanded: settings.expanded(.tags)) {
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
                    .sidebarTag(Row.tag(tag.name), tab: window.activeTab) { selectedRow }
                    .dropDestination(for: URL.self) { urls, _ in
                        TagStore.toggle(tag.name, on: urls.filter { !TagStore.tags(of: $0).contains(tag.name) })
                        return true
                    }
                    .contextMenu { TagMenu(tag: tag) }
                }
            }
            }

            if settings.shows(.searches), !searches.items.isEmpty { searchesSection }
        }
        .onAppear { NetworkBrowser.shared.start() }
        .onKeyPress(.return) {
            guard renaming == nil, let row = keyboardRow else { return .ignored }
            keyboardRow = nil
            activate(row)
            return .handled
        }
        // Going anywhere drops a row that was only selected.
        .onChange(of: window.activeTab.id) { _, _ in keyboardRow = nil }
        .onReceive(window.activeTab.$url.dropFirst()) { _ in keyboardRow = nil }
        .listStyle(.sidebar)
        .background(SourceListSelectionOff())
    }

    /// Saved searches: a click opens the results, counted again.
    private var searchesSection: some View {
        Section("Searches", isExpanded: settings.expanded(.searches)) {
            ForEach(searches.items) { search in
                symbolRow(search.name, symbol: "magnifyingglass", rename: "search:\(search.id)",
                          tinted: !searchFolderMissing(search)) { searches.rename(search.id, to: $0) }
                    .opacity(searchFolderMissing(search) ? 0.5 : 1)
                    .help(searchFolderMissing(search)
                          ? String(localized: "The folder “\(LocalNames.shared.title(for: search.folderURL))” is not available.")
                          : searchTooltip(search))
                    .accessibilityHint(searchFolderMissing(search)
                          ? String(localized: "The folder “\(LocalNames.shared.title(for: search.folderURL))” is not available.")
                          : "")
                    .sidebarTag(Row.search(search.id), tab: window.activeTab) { selectedRow }
                    .contextMenu {
                        Button("Open in New Tab") { openSearch(search, newTab: true) }
                            .disabled(searchFolderMissing(search))
                        Button("Rename") { startRename("search:\(search.id)", search.name) }
                        Divider()
                        Button("Remove from Searches") {
                            if renaming == "search:\(search.id)" { renaming = nil }
                            searches.remove(search.id)
                        }
                    }
            }
            .onMove { searches.move(from: $0, to: $1) }
    }
    }

    /// One sidebar row, as the list's selection sees it.
    enum Row: Hashable {
        case recents, favorite(UUID), search(UUID), folder(URL), phone(String), server(UUID), host(String), tag(String)
    }

    /// The row of the folder the active tab shows, if the sidebar has one for exactly that
    /// folder (as in Finder; a subfolder selects nothing).
    private var currentRow: Row? {
        let url = window.activeTab.url
        // A saved search on a server shows the server's folder with the text typed in: it is the
        // search that is selected, not the server.
        if window.activeTab.isServerSearch, let text = window.activeTab.searchText,
           let scope = window.activeTab.searchScope,
           let id = SavedSearchStore.match(in: searches.items, text: text, address: ServerSearch.address(of: scope)) {
            return .search(id)
        }
        switch VirtualLocation(url) {
        case .recents?: return .recents
        case .tag(let name)?: return .tag(name)
        case .search(let text, let folder)?:
            return searches.items.first { !$0.isServer && $0.text == text && $0.folderURL.plainPath == folder.plainPath }
                .map { .search($0.id) }
        default: break
        }
        if url.isMTP, url.path == "/" || url.path.isEmpty, let key = url.host { return .phone(key) }
        guard url.isFileURL else {
            // A server folder (SFTP, FTP, S3): its server's row when the tab shows the start folder.
            return servers.servers.first { servers.state($0).mountURL?.normalized == url.normalized }.map { .server($0.id) }
        }
        // By the text of the paths: this runs whenever the sidebar is drawn, and asking the disk here held the
        // whole window while a share did not answer (#101).
        let path = url.plainPath
        if let fav = favorites.items.first(where: { $0.url.plainPath == path }) { return .favorite(fav.id) }
        if let server = servers.servers.first(where: { servers.state($0).mountURL.map { $0.isFileURL && $0.plainPath == path } ?? false }) {
            return .server(server.id)
        }
        let folders = volumes.local.map(\.url) + [trash.url] + clouds.drives.map(\.url) + volumes.network.map(\.url)
        return folders.first { $0.plainPath == path }.map(Row.folder)
    }

    /// What the list shows as selected.
    private var selectedRow: Row? { keyboardRow ?? currentRow }

    /// A click opens the row. The arrow keys open it too, except a row that would start a
    /// connection: going down through "Remote" started a mount for every saved server and a
    /// connect dialog for every computer passed. Such a row is selected and waits for Return.
    private func choose(_ row: Row) {
        if NSApp.currentEvent?.type == .keyDown, connects(row) {
            keyboardRow = row
            return
        }
        keyboardRow = nil
        activate(row)
    }

    /// True when opening the row has to connect to something first.
    private func connects(_ row: Row) -> Bool {
        switch row {
        case .server(let id): return servers.servers.first { $0.id == id }.map { servers.state($0).mountURL == nil } ?? false
        case .host, .phone: return true
        case .favorite(let id): return favorites.items.first { $0.id == id }.map { !MountTable.isAvailable($0.path) } ?? false
        case .search(let id): return searches.items.first { $0.id == id }?.isServer ?? false
        case .recents, .folder, .tag: return false
        }
    }

    /// Opens a row.
    private func activate(_ row: Row) {
        switch row {
        case .recents: window.open(VirtualLocation.recents.url)
        case .favorite(let id): if let fav = favorites.items.first(where: { $0.id == id }) { openFavorite(fav) }
        case .folder(let url): window.open(url)
        case .phone(let key):
            guard let phone = phones.phones.first(where: { $0.key == key }) else { return }
            if MTPHousekeeping.mounterReady && !MTPHousekeeping.browsedByChoice.contains(key) {
                guard PhoneDetector.explain(phone) else { return }
                MTPHousekeeping.browsedByChoice.insert(key)
            }
            window.open(phone.rootURL)
        case .server(let id): if let server = servers.servers.first(where: { $0.id == id }) { openServer(server) }
        case .host(let name): if let host = network.hosts.first(where: { $0.name == name }) { connectHost(host) }
        case .tag(let name): window.open(VirtualLocation.tag(name).url)
        case .search(let id):
            guard let search = searches.items.first(where: { $0.id == id }) else { return }
            openSearch(search, newTab: false)
        }
    }

    /// Opens a saved search. The results are counted again; a folder that is gone (an unplugged disk)
    /// has none to show. On a server the folder is connected first: when that fails the error shows
    /// as for any folder and no search starts.
    private func openSearch(_ search: SavedSearch, newTab: Bool) {
        guard search.isServer else {
            if searchFolderMissing(search) { NSSound.beep(); return }
            let url = VirtualLocation.search(search.text, in: search.folderURL).url
            if newTab { window.activePane.newTab(url) } else { window.open(url) }
            return
        }
        guard let url = search.serverURL, let target = RemoteTarget(url) else { NSSound.beep(); return }
        // The pane and tab the user clicked in: connecting takes a while and they may switch tabs.
        let pane = window.activePane
        let tab = pane.activeTab
        let clickedURL = tab.url
        Task {
            guard await connectForSearch(url, target: target) else { return }
            // Closed, hidden or moved on meanwhile: nothing to open.
            let situation = SavedSearchOpening.Situation(
                windowClosed: window.isClosed,
                paneExists: window.panes.contains(where: { $0.id == pane.id }),
                paneVisible: window.dualPane || window.panes.first?.id == pane.id,
                tabExists: pane.tabs.contains(where: { $0.id == tab.id }),
                tabStayed: tab.url == clickedURL)
            guard SavedSearchOpening.mayOpen(situation, newTab: newTab) else { return }
            if newTab {
                pane.newTab(url)
                pane.activeTab.startServerSearch(search.text, in: url)
            } else {
                tab.go(to: url)
                tab.startServerSearch(search.text, in: url)
            }
        }
    }

    /// Connects the server of a saved search: through the saved server when there is one (its
    /// password, key and dialogs), otherwise with the session the address names. False after the error was shown.
    private func connectForSearch(_ url: URL, target: RemoteTarget) async -> Bool {
        if let server = servers.servers.first(where: { $0.remoteTarget == target }) {
            return await servers.connect(server) != nil
        }
        do {
            _ = try await offMainBlocking { try RemoteSessions.client(for: url).stat(url.path.isEmpty ? "/" : url.path).permissions }
            return true
        } catch {
            Alerts.error(String(localized: "Could not connect to \(target.display)", comment: "%@ is a server name"), error)
            return false
        }
    }

    private func searchTooltip(_ search: SavedSearch) -> String {
        guard let url = search.serverURL else { return VirtualLocation.search(search.text, in: search.folderURL).title }
        return VirtualLocation.search(search.text, in: url).title + "\n" + (search.address ?? "")
    }

    /// A server group's heading row: an arrow and the name. A click anywhere on it folds or unfolds the group.
    private func groupRow(_ group: ServerGroup) -> some View {
        let key = "group:\(group.id)"
        return HStack(spacing: 6) {
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(group.collapsed ? 0 : 90))
                .frame(width: 10)
            Label {
                editableName(group.name, key: key) { name in
                    if !name.isEmpty { serverGroups.rename(group.id, to: name) }
                }
            } icon: { Image(systemName: "folder") }
        }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            // While the name is typed, a click in the field or a space must not fold the group.
            .onTapGesture { if renaming != key { serverGroups.setCollapsed(group.id, !group.collapsed) } }
            // .combine would hide the text field while the name is typed.
            .accessibilityElement(children: renaming == key ? .contain : .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(group.collapsed ? String(localized: "Expand") : String(localized: "Collapse"))
            .accessibilityAction { if renaming != key { serverGroups.setCollapsed(group.id, !group.collapsed) } }
            .contextMenu {
                Button("Rename") { startRename(key, group.name) }
                Button("Delete Group…") {
                    if renaming == key { renaming = nil }
                    servers.confirmRemove(group)
                }
            }
    }

    /// One saved server's row. Rows of a folded group are not in the list, so the arrow keys skip them.
    @ViewBuilder private func serverRow(_ server: Server) -> some View {
        ServerRow(server: server, state: servers.state(server), tab: window.activeTab,
                  selected: { selectedRow == Row.server(server.id) }) {
            editableName(server.name, key: "server:\(server.id)") { name in
                // The current record, not the one captured when the field appeared (it may have changed or gone).
                guard !name.isEmpty, var renamed = servers.servers.first(where: { $0.id == server.id }) else { return }
                renamed.name = name
                servers.add(renamed, password: nil)
            }
        }
            .sidebarTag(Row.server(server.id), tab: window.activeTab) { selectedRow }
            .contextMenu {
                Button("Connect and Open") { openServer(server) }
                Button("Open in New Tab") { openServer(server, newTab: true) }
                if servers.state(server).mountURL != nil {
                    Button("Disconnect") { servers.disconnect(server) }
                }
                Divider()
                Menu("Move to Group") {
                    Button("No Group") { servers.assign(server.id, to: nil) }
                        .disabled(serverGroups.group(server.groupID) == nil)
                    if !serverGroups.groups.isEmpty { Divider() }
                    ForEach(serverGroups.groups) { group in
                        Button(group.name) { servers.assign(server.id, to: group.id) }
                            .disabled(server.groupID == group.id)
                    }
                }
                Divider()
                Button("Rename") { startRename("server:\(server.id)", server.name) }
                Button("Edit…") { window.editingServer = server; window.showConnectSheet = true }
                Button("Remove Server…") {
                    if renaming == "server:\(server.id)" { renaming = nil }
                    servers.confirmRemove(server)
                }
            }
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
                .focused($renameFocused, equals: key)
                .onAppear {
                    pendingCommit = commit
                    DispatchQueue.main.async { renameFocused = key }
                }
                .onSubmit { finishRename(key, commit) }
                .onExitCommand { renaming = nil }
                .onChange(of: renameFocused) { old, now in if old == key && now != key { finishRename(key, commit) } }
        } else {
            Text(title).lineLimit(1)
        }
    }

    private func startRename(_ key: String, _ current: String) {
        // A name still being typed on another row is saved first, as when the click lands elsewhere.
        if let old = renaming, old != key, let commit = pendingCommit {
            renaming = nil
            commit(draft.trimmingCharacters(in: .whitespaces))
        }
        draft = current
        renaming = key
    }

    private func finishRename(_ key: String, _ commit: (String) -> Void) {
        guard renaming == key else { return }
        renaming = nil
        commit(draft.trimmingCharacters(in: .whitespaces))
    }

    /// A sidebar list paints symbols in the system accent colour; they take Bamboo's highlight
    /// colour instead, like the folder icons. A greyed row keeps them grey.
    private func symbolRow(_ title: String, symbol: String, rename key: String? = nil, tinted: Bool = true,
                           commit: @escaping (String) -> Void = { _ in }) -> some View {
        Label { editableName(title, key: key, commit: commit) } icon: {
            Image(systemName: symbol).foregroundStyle(tinted ? AnyShapeStyle(Color(nsColor: iconTint.color)) : AnyShapeStyle(.secondary))
        }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
    }

    private func connectHost(_ host: NetworkBrowser.Host) {
        Task { if let url = await network.connect(host) { window.open(url) } }
    }

    /// A row in the Phones section.
    enum PhoneRow: Identifiable {
        /// Mounted by Droidmount or Bamboo Phones.
        case disk(VolumesStore.Volume)
        /// A mounter is ready but the phone has no volume yet.
        case waiting(PluggedPhone)
        /// No mounter: Bamboo Files browses the phone itself.
        case browse(PluggedPhone)

        var id: String {
            switch self {
            case .disk(let v): "disk:" + v.url.path
            case .waiting(let p), .browse(let p): "phone:" + p.key
            }
        }
    }

    /// Phone volumes first, then plugged-in phones without one. Volumes and phones are matched
    /// by name (Droidmount names the volume after the phone).
    private var phoneRows: [PhoneRow] {
        let disks = volumes.local.filter(\.isPhone)
        var names = disks.map(\.name)
        var rows = disks.map(PhoneRow.disk)
        for phone in phones.phones {
            if let i = names.firstIndex(of: phone.name) { names.remove(at: i); continue }
            let waiting = MTPHousekeeping.mounterReady && !MTPHousekeeping.browsedByChoice.contains(phone.key)
            rows.append(waiting ? .waiting(phone) : .browse(phone))
        }
        return rows
    }

    /// Ends Bamboo's own session with the phone; its tabs go home.
    private func closePhone(_ phone: PluggedPhone) {
        MTPHousekeeping.eject(phone.key)
    }

    private func ejectButton(_ url: URL) -> some View {
        Button { volumes.eject(url) } label: {
            Image(systemName: "eject.fill").font(.caption)
                .accessibilityLabel(String(localized: "Eject “\(url.lastPathComponent)”"))
        }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Eject “\(url.lastPathComponent)”")
    }

    /// A row whose icon is the path's own, loaded off the main thread (BAM-150): the placeholder
    /// shows at once, a sleeping disk holds up only its own row.
    private func pathRow(_ title: String, path: String, themed: Bool?, placeholder: NSImage, rename key: String? = nil,
                         commit: @escaping (String) -> Void = { _ in }) -> some View {
        Label { editableName(title, key: key, commit: commit) } icon: {
            LoadedIcon(path: path, modified: nil, themed: themed, placeholder: placeholder) { icon in
                Image(nsImage: icon).resizable().frame(width: 20, height: 20)
            }
        }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
    }

    /// A favourite on a network share or an unmounted volume gets the plain folder icon: the real one
    /// is read from the share, which waits while its server sleeps. Others load their own.
    @ViewBuilder private func favoriteRow(_ fav: Favorite) -> some View {
        let path = fav.path
        let plain = FolderIcon.themed(FileIcons.quick(name: "", isDirectory: true, isPackage: false))
        let onShare = volumes.network.contains { path == $0.url.path || path.hasPrefix($0.url.path + "/") }
        let unmounted = path.hasPrefix("/Volumes/") && !MountTable.isAvailable(path)
        if onShare || unmounted {
            row(fav.name, icon: plain, rename: "favorite:\(fav.id)") { favorites.rename(fav.id, to: $0) }
        } else {
            pathRow(fav.name, path: path, themed: nil, placeholder: plain, rename: "favorite:\(fav.id)") { favorites.rename(fav.id, to: $0) }
        }
    }

    /// True when the folder a saved search looks in is not there (checked without touching a network volume).
    private func searchFolderMissing(_ search: SavedSearch) -> Bool {
        !search.isServer && !MountTable.isAvailable(search.folder)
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

    /// Added to the tooltip of a mounted share that is not a saved server.
    private static var mountedNote: String {
        String(localized: "Not saved: it disappears when it is disconnected. Right-click to add it to Servers.")
    }

    /// Added to the tooltip of a computer on the network that is not a saved server.
    private static var unsavedNote: String {
        String(localized: "Not saved: it disappears when the network changes. Right-click to add it to Servers.")
    }

    /// A computer found on the network. SFTP needs the host name Bonjour resolves; the others
    /// use the announced name with .local, as Server.isHost expects.
    private func saveAsServer(_ host: NetworkBrowser.Host) {
        let proto: NetProtocol = [.smb, .nfs, .webdav, .sftp].first { host.protocols.contains($0) } ?? .smb
        let name = names.name("host:\(host.name)", default: host.name)
        Task {
            var address = host.name.replacingOccurrences(of: " ", with: "-") + ".local"
            if proto == .sftp, let (resolved, port) = await BonjourResolver.resolve(name: host.name, type: "_sftp-ssh._tcp.") {
                address = port == 22 ? resolved : "\(resolved):\(port)"
            }
            window.editingServer = Server(name: name, proto: proto, host: address, share: "")
            window.showConnectSheet = true
        }
    }

    private func saveAsServer(_ vol: VolumesStore.Volume) {
        guard let remote = vol.remoteURL, let scheme = remote.scheme?.lowercased() else { return }
        let proto: NetProtocol = scheme == "nfs" ? .nfs : (scheme.hasPrefix("http") ? .webdav : .smb)
        let host = remote.port.map { "\(remote.host ?? ""):\($0)" } ?? (remote.host ?? "")
        var server = Server(name: vol.name, proto: proto, host: host,
                            share: String(remote.path.drop(while: { $0 == "/" })), user: remote.user ?? "")
        // A volume mounted over http is saved as a plain-HTTP server; as an https one it would not match the volume.
        if proto == .webdav, scheme == "http" { server.webdavPlainHTTP = true }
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
    /// The selection band is the tint at 0.42, so a coloured icon can vanish on it: the selected
    /// row draws its icon in the primary colour. Redrawn when the folder changes, like SidebarSelection.
    let tab: TabModel
    let selected: () -> Bool
    @ViewBuilder let name: () -> Name
    @State private var shownURL: URL?
    /// The search text too: a search on a server moves the selected row without a change of folder.
    @State private var shownSearch: String?

    var body: some View {
        _ = shownURL
        _ = shownSearch
        return HStack(spacing: 6) {
            // A Label like the other sidebar rows, so names start in the same column.
            Label { name() } icon: {
                ServerIcon(server: server, selected: selected())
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
        // Like the other Remote rows: the full name, then the protocol and the address (BAM-40).
        .help(server.name + "\n" + server.proto.title + ": " + server.displayAddress)
        .onReceive(tab.$url) { if $0 != shownURL { shownURL = $0 } }
        .onReceive(tab.$searchText) { if $0 != shownSearch { shownSearch = $0 } }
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

extension Settings {
    /// Whether a sidebar section is open, for `Section(isExpanded:)`.
    func expanded(_ section: SidebarSection) -> Binding<Bool> { expanded(section.rawValue) }

    func expanded(_ section: String) -> Binding<Bool> {
        Binding(get: { !self.collapsedSections.contains(section) },
                set: { open in
                    if open { self.collapsedSections.remove(section) } else { self.collapsedSections.insert(section) }
                })
    }
}

/// The sidebar's selected row in Bamboo's highlight colour, like the file lists (TintedRowView):
/// a sidebar list draws its selection in the system accent colour, which ignores Settings.
private struct SidebarSelection: ViewModifier {
    let row: Sidebar.Row
    /// The band follows the folder the active tab shows: the sidebar itself is not redrawn when
    /// only that changes. Only the folder is watched, not the whole tab: as an observed object
    /// every row worked out the current row again on each selection change in the file list.
    let tab: TabModel
    let current: () -> Sidebar.Row?
    @Environment(\.controlActiveState) private var active
    @ObservedObject private var tint = IconTint.shared
    @State private var shownURL: URL?
    @State private var shownSearch: String?

    func body(content: Content) -> some View {
        // Read here on purpose: a state the body does not read does not redraw it, and the band
        // stayed on the old row after going to another folder.
        _ = shownURL
        _ = shownSearch
        let selected = current() == row
        return content.listRowBackground(
            RoundedRectangle(cornerRadius: TintedRowView.radius)
                .fill(Color(nsColor: tint.color).opacity(selected ? (active == .inactive ? 0.22 : 0.42) : 0))
                .padding(.horizontal, TintedRowView.inset)
        )
        .onReceive(tab.$url) { if $0 != shownURL { shownURL = $0 } }
        .onReceive(tab.$searchText) { if $0 != shownSearch { shownSearch = $0 } }
    }
}

extension View {
    /// The row's identity for the sidebar's selection, with its selection band.
    func sidebarTag(_ row: Sidebar.Row, tab: TabModel, current: @escaping () -> Sidebar.Row?) -> some View {
        tag(row).modifier(SidebarSelection(row: row, tab: tab, current: current))
    }
}

/// Turns off the system's own selection drawing in the window's sidebar list (the one table in
/// source-list style), so only SidebarSelection's band shows. Selection and arrow keys stay.
private struct SourceListSelectionOff: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ view: NSView, context: Context) { (view as? Probe)?.apply() }

    final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in self?.apply() }
        }

        func apply() {
            guard let root = window?.contentView else { return }
            var stack = [root]
            while let view = stack.popLast() {
                if let table = view as? NSTableView, table.style == .sourceList {
                    if table.selectionHighlightStyle != .none { table.selectionHighlightStyle = .none }
                    return
                }
                stack.append(contentsOf: view.subviews)
            }
        }
    }
}

/// The + beside the heading of the servers. It is the one place in the window for a new server, now that
/// the header has no Connect button, so it stands by the word it belongs to, in full strength, with room
/// to hit it. (It was a caption-sized grey sign at the far edge, beside the arrow that folds the section.)
private struct AddServerButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color.primary.opacity(hovering ? 1 : 0.75))
                .frame(width: 20, height: 18)
                .background(Color.primary.opacity(hovering ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Add a server: SMB, NFS, WebDAV, SFTP, FTP, S3")
        .accessibilityLabel(String(localized: "Add Server"))
    }
}
