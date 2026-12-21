import AppKit
import SwiftUI

/// Settings > Servers: the saved servers, added, edited, removed and put in order, and the groups
/// they sit in. It works when the Remote section of the sidebar is hidden, which is the only other
/// place to do this.
struct ServerSettings: View {
    @ObservedObject private var store = ServerStore.shared
    @ObservedObject private var groups = ServerGroupStore.shared
    /// The connect dialog is a sheet of this card, with a window model of its own: it only saves here.
    @StateObject private var sheetWindow = WindowModel()
    @State private var showSheet = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            List {
                // Servers outside any group come first, without a header.
                ForEach(store.servers.filter { $0.groupID == nil }) { row($0) }
                    .onMove { store.move(in: nil, from: $0, to: $1) }
                ForEach(groups.groups) { group in
                    Section {
                        if !group.collapsed {
                            ForEach(store.servers.filter { $0.groupID == group.id }) { row($0) }
                                .onMove { store.move(in: group.id, from: $0, to: $1) }
                        }
                    } header: {
                        GroupHeader(group: group, count: store.servers.filter { $0.groupID == group.id }.count,
                                    remove: { confirmRemove(group) })
                            .dropDestination(for: String.self) { items, _ in
                                for id in items.compactMap({ UUID(uuidString: $0) }) { store.assign(id, to: group.id) }
                                return !items.isEmpty
                            }
                    }
                }
            }
            .listStyle(.bordered)
            .alternatingRowBackgrounds()
            .frame(height: SettingsList.height(rows: listRows, rowHeight: 46))
            .overlay {
                if store.servers.isEmpty && groups.groups.isEmpty {
                    Text("No saved servers").foregroundStyle(.secondary)
                }
            }
            HStack {
                Button { edit(nil) } label: { Label("Add Server…", systemImage: "plus") }
                Button { groups.add(name: String(localized: "New Group")) } label: { Label("Add Group", systemImage: "folder.badge.plus") }
                Spacer()
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Drag to reorder. The sidebar shows the servers in this order.")
                Text("Drag the grip onto a group name, or use the menu on a row, to move a server into a group.")
            }
            .font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .sheet(isPresented: $showSheet) {
            ConnectSheet(window: sheetWindow, openURL: { url in WindowRestore.openWindows.last?.open(url) })
        }
    }

    /// Rows the list shows, for its height. A group header is a little lower than a server's two lines.
    private var listRows: CGFloat {
        var rows = CGFloat(store.servers.filter { $0.groupID == nil }.count)
        for group in groups.groups {
            rows += 0.7
            if !group.collapsed { rows += CGFloat(store.servers.filter { $0.groupID == group.id }.count) }
        }
        return rows
    }

    private func row(_ server: Server) -> some View {
        HStack(spacing: 10) {
            // Only the grip is draggable to a group: the rest of the row is the list's own reordering.
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                .draggable(server.id.uuidString)
                .accessibilityHidden(true)
            ServerIcon(server: server).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(server.name).lineLimit(1)
                Text(verbatim: "\(server.proto.title) · \(server.displayAddress)")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Menu {
                Button("No Group") { store.assign(server.id, to: nil) }.disabled(server.groupID == nil)
                if !groups.groups.isEmpty { Divider() }
                ForEach(groups.groups) { group in
                    Button(group.name) { store.assign(server.id, to: group.id) }.disabled(server.groupID == group.id)
                }
            } label: {
                Image(systemName: "folder").accessibilityLabel(String(localized: "Group of “\(server.name)”"))
            }
            .menuStyle(.borderlessButton).fixedSize()
            .help("Move to a group")
            Button("Edit…") { edit(server) }
            Button {
                store.confirmRemove(server)
            } label: {
                Image(systemName: "minus.circle")
                    .accessibilityLabel(String(localized: "Remove “\(server.name)”"))
            }
            .buttonStyle(.borderless)
            .help("Remove the server")
        }
    }

    private func confirmRemove(_ group: ServerGroup) {
        if store.servers.contains(where: { $0.groupID == group.id }) {
            let alert = NSAlert()
            alert.messageText = String(localized: "Delete the group “\(group.name)”?", comment: "%@ is a group name")
            alert.informativeText = String(localized: "The servers in it are not deleted; they move out of the group.")
            alert.addButton(withTitle: String(localized: "Delete Group"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        store.removeGroup(group.id)
    }

    private func edit(_ server: Server?) {
        sheetWindow.editingServer = server
        showSheet = true
    }
}

/// A group's header in the Servers list: fold arrow, a name that is edited in place, and delete.
private struct GroupHeader: View {
    let group: ServerGroup
    let count: Int
    let remove: () -> Void
    @ObservedObject private var groups = ServerGroupStore.shared
    @State private var name = ""

    var body: some View {
        HStack(spacing: 6) {
            Button { groups.setCollapsed(group.id, !group.collapsed) } label: {
                Image(systemName: group.collapsed ? "chevron.right" : "chevron.down").frame(width: 14)
                    .accessibilityLabel(group.collapsed ? String(localized: "Expand") : String(localized: "Collapse"))
            }
            .buttonStyle(.borderless)
            TextField("Group name", text: $name)
                .textFieldStyle(.plain).font(.headline)
                .onSubmit(commit)
            Text("\(count)").foregroundStyle(.secondary)
            Button(action: remove) {
                Image(systemName: "minus.circle").accessibilityLabel(String(localized: "Delete “\(group.name)”"))
            }
            .buttonStyle(.borderless)
            .help("Delete the group; its servers stay")
        }
        .onAppear { name = group.name }
        .onChange(of: group.name) { name = group.name }
        // Leaving the field with a half-typed name keeps it, like Return.
        .onDisappear(perform: commit)
    }

    private func commit() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { name = group.name } else if trimmed != group.name { groups.rename(group.id, to: trimmed) }
    }
}
