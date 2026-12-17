import AppKit
import Combine
import Foundation

/// A named group of saved servers in the sidebar. The order of the groups is the order of the list.
struct ServerGroup: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    /// Folded in the sidebar.
    var collapsed = false
}

/// What a server needs for grouping; `Server` adopts it.
protocol ServerGrouped {
    var groupID: UUID? { get set }
}

enum ServerAppearance {
    /// Colours a server's icon can have: an index into the app's palette. nil is the default colour.
    static let colorCount = 8

    /// A stored index outside the palette (a newer build wrote it) means the default colour.
    static func validColor(_ index: Int?) -> Int? {
        guard let index, index >= 0, index < colorCount else { return nil }
        return index
    }

    /// A stored symbol name this macOS does not know (a newer build wrote it, or "") means the
    /// protocol's own symbol.
    static func validSymbol(_ name: String?) -> String? {
        guard let name, !name.isEmpty, NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil else { return nil }
        return name
    }

    /// Moves items the way SwiftUI's onMove gives them.
    static func move<T>(_ items: inout [T], from source: IndexSet, to destination: Int) {
        let moving = source.sorted().map { items[$0] }
        let before = source.filter { $0 < destination }.count
        for i in source.sorted(by: >) { items.remove(at: i) }
        items.insert(contentsOf: moving, at: destination - before)
    }

    /// Deleting a group only returns its servers to "ungrouped"; the servers and their order stay.
    static func ungroup<S: ServerGrouped>(_ servers: inout [S], group id: UUID) {
        for i in servers.indices where servers[i].groupID == id { servers[i].groupID = nil }
    }

    /// Reorders the servers of one group (nil: the ungrouped ones) the way onMove gives offsets within
    /// that group. The other servers keep their places; the group's servers refill their own slots.
    static func moveWithin<S: ServerGrouped>(_ servers: inout [S], group id: UUID?, from source: IndexSet, to destination: Int) {
        let slots = servers.indices.filter { servers[$0].groupID == id }
        var members = slots.map { servers[$0] }
        move(&members, from: source, to: destination)
        for (slot, member) in zip(slots, members) { servers[slot] = member }
    }

    /// Puts a server into a group (nil: ungrouped) after that group's last server, so what Settings
    /// shows is also the saved order.
    static func assign<S: ServerGrouped & Identifiable>(_ servers: inout [S], _ serverID: S.ID, to id: UUID?) {
        guard let from = servers.firstIndex(where: { $0.id == serverID }), servers[from].groupID != id else { return }
        var moved = servers.remove(at: from)
        moved.groupID = id
        let last = servers.lastIndex { $0.groupID == id }
        servers.insert(moved, at: last.map { $0 + 1 } ?? servers.endIndex)
    }
}

/// Saved server groups, kept like the tag list. The servers themselves stay in ServerStore, in the
/// order they are shown; a server points at its group with `groupID`.
@MainActor
final class ServerGroupStore: ObservableObject {
    static let key = "serverGroups"

    @Published private(set) var groups: [ServerGroup]
    private let writer: SavedList.Writer<ServerGroup>

    init(defaults: UserDefaults = .standard, askStartOver: (() -> Bool)? = nil) {
        let saved = SavedList.load(ServerGroup.self, key: Self.key, defaults: defaults) ?? []
        writer = SavedList.Writer(key: Self.key, base: saved, defaults: defaults, askStartOver: askStartOver)
        groups = saved
    }

    func group(_ id: UUID?) -> ServerGroup? { id.flatMap { id in groups.first { $0.id == id } } }

    @discardableResult
    func add(name: String) -> ServerGroup {
        let group = ServerGroup(name: name)
        groups.append(group)
        save()
        return group
    }

    func rename(_ id: UUID, to name: String) {
        guard let i = groups.firstIndex(where: { $0.id == id }) else { return }
        groups[i].name = name
        save()
    }

    func setCollapsed(_ id: UUID, _ collapsed: Bool) {
        guard let i = groups.firstIndex(where: { $0.id == id }), groups[i].collapsed != collapsed else { return }
        groups[i].collapsed = collapsed
        save()
    }

    /// Moves groups the way SwiftUI's onMove gives them.
    func move(from source: IndexSet, to destination: Int) {
        var rest = groups
        ServerAppearance.move(&rest, from: source, to: destination)
        groups = rest
        save()
    }

    /// Removes the group only; ServerStore.removeGroup also returns its servers to ungrouped.
    func remove(_ id: UUID) {
        groups.removeAll { $0.id == id }
        save()
    }

    private func save() { writer.save(groups) }
}
