import SwiftUI

/// One space map window's state: the growing scan, the folder shown and what is selected.
@MainActor
final class SpaceMapModel: ObservableObject {
    enum State { case scanning, done, stopped }
    enum Selection: Hashable {
        /// A file or folder, by names from the top of the scan.
        case item([String])
        /// The "smaller items" tile of the folder at this path.
        case smaller([String])
    }

    let root: URL
    @Published private(set) var tree: DiskTree
    @Published private(set) var state = State.scanning
    /// The folder shown, as names below the top of the scan.
    @Published private(set) var folder: [String] = []
    @Published private(set) var selection: Selection?
    /// Whether Full Disk Access was on when this scan began: folders still closed then are the
    /// system's own (protected by SIP), not something the user can open up.
    private(set) var hadFullDiskAccess = FileAccess.hasFullDiskAccess
    /// Items moved out of the map after Move to Trash, kept so Undo can put them back.
    private struct Trashed {
        let path: [String]
        let node: DiskNode
        /// False while the Trash call has not answered; true once it said the item is gone.
        var gone: Bool
        /// Polls left to notice that the item came back (Undo, a restore). 0: no longer followed.
        var polls = SpaceMapModel.followPolls
        /// True once it came back into the map: then a poll that finds it gone again (Redo) takes it out.
        var back = false
        var followed: Bool { (gone || back) && polls > 0 }
    }
    /// How long a removed item is followed for a return: 2 minutes, one poll a second.
    private nonisolated static let followPolls = 120
    private var trashed: [Trashed] = []
    /// `FileUndo.serial` right after the map's own Move to Trash; Undo is offered only while no
    /// other operation has registered a newer step.
    private var undoSerial: Int?
    /// The undo manager that took that step (the window in front may be another one by now).
    private weak var undoManager: UndoManager?
    private var watch: Task<Void, Never>?
    /// What Edit > Undo would do now, when something was moved to the Trash from this map.
    @Published private(set) var undoTitle: String?
    /// An item came back (Undo) where the map has no folder for it any more: only a new scan knows.
    @Published private(set) var needsScan = false
    /// Set when Move to Trash found that the disk is not what the map shows: nothing was deleted.
    @Published private(set) var trashRefused: String?
    private var task: Task<Void, Never>?
    private var started = false
    /// Counts snapshots, so a cached layout knows when it is out of date.
    private var version = 0
    private var cache: (version: Int, folder: [String], size: CGSize, cards: [TreemapCard])?
    /// The card (item of the folder shown) under the mouse, in the map or in the list; both
    /// highlight it. `hoverTile` is the piece inside it when the mouse is on one.
    @Published var hoverCard: Selection?
    @Published var hoverTile: Selection?
    /// Set by the window from the system setting: no animation when it is on.
    var reduceMotion = false

    init(root: URL) {
        self.root = root
        tree = DiskTree(root: DiskNode(name: SpaceMapModel.title(of: root), allocated: 0, isDirectory: true))
    }

    private static func title(of url: URL) -> String { url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent }

    func startOnce() {
        guard !started else { return }
        start()
    }

    /// Scans again from nothing (also after Full Disk Access was turned on).
    func start() {
        task?.cancel()
        started = true
        hadFullDiskAccess = FileAccess.hasFullDiskAccess
        state = .scanning
        version += 1
        tree = DiskTree(root: DiskNode(name: SpaceMapModel.title(of: root), allocated: 0, isDirectory: true))
        folder = []
        selection = nil
        trashed = []
        undoSerial = nil
        undoManager = nil
        watch?.cancel()
        watch = nil
        undoTitle = nil
        needsScan = false
        trashRefused = nil
        let url = root
        task = Task { [weak self] in
            for await snapshot in DiskTree.scan(url) {
                guard let self, !Task.isCancelled else { return }
                var snapshot = snapshot
                // The walk may have counted an item that was moved to the Trash meanwhile.
                for item in self.trashed where item.gone && !item.back { _ = snapshot.remove(at: item.path) }
                self.tree = snapshot
                self.version += 1
            }
            guard let self, !Task.isCancelled else { return }
            self.state = .done
        }
    }

    /// Ends the walk; the map keeps what was found. Also what closing the window does.
    func stop() {
        task?.cancel()
        task = nil
        if state == .scanning { state = .stopped }
    }

    /// Ends the window's work: the scan and the watch over trashed items.
    func close() {
        stop()
        watch?.cancel()
        watch = nil
    }

    func url(of path: [String]) -> URL { path.reduce(root) { $0.appendingPathComponent($1) } }

    /// Moves the item to the Trash (the app's one way: Undo, and a volume without a Trash asks
    /// first), then takes it out of the map and adds up the folders again, without a new scan.
    func moveToTrash(_ path: [String]) {
        guard !path.isEmpty, let node = tree.root.node(at: path) else { return }
        let target = url(of: path)
        // The map can be minutes old: look once more at the disk right before deleting. A folder
        // that took the file's place, or a link that took a folder's, would send something else to the Trash.
        if DiskNode.differsOnDisk(root: root, path: path, isDirectory: node.isDirectory) {
            trashRefused = String(localized: "“\(target.lastPathComponent)” has changed since the scan, so it was not moved to the Trash. Scan again to see what is there now.", comment: "Space map; %@ is a file name")
            needsScan = true
            return
        }
        trashed.removeAll { $0.path == path }
        trashed.append(Trashed(path: path, node: node, gone: false))
        let before = FileUndo.serial
        // The Trash call says what it did, also when it deletes later off the main thread: the
        // map follows that answer and not the disk, which on a slow share may take long.
        FileQueue.trash([target]) { [weak self] removed in
            self?.trashEnded(path, removed: removed.contains { $0.normalized == target.normalized })
        }
        if FileUndo.serial != before {
            undoSerial = FileUndo.serial
            undoManager = FileUndo.lastManager
        }
        refreshUndo()
    }

    private func trashEnded(_ path: [String], removed: Bool) {
        guard let i = trashed.firstIndex(where: { $0.path == path && !$0.gone }) else { return }
        guard removed else {
            // Cancelled or failed: the item stays where it was.
            trashed.remove(at: i)
            // Its undo step is off the list again: the newest one there is not the map's.
            undoSerial = nil
            refreshUndo()
            return
        }
        if tree.remove(at: path) != nil {
            version += 1
            if case .item(let selected)? = selection, tree.root.node(at: selected) == nil { selection = nil }
        }
        trashed[i].gone = true
        refreshUndo()
        startWatch()
    }

    /// Edit > Undo for what the map moved to the Trash: the map takes the item back when it is on disk again.
    func undoTrash() {
        guard undoSerial == FileUndo.serial, let manager = undoManager, manager.canUndo else { return }
        undoSerial = nil
        undoManager = nil
        // The undone item may have been followed for the full time already: follow it again.
        for i in trashed.indices where trashed[i].gone && !trashed[i].back { trashed[i].polls = SpaceMapModel.followPolls }
        manager.undo()
        refreshUndo()
        startWatch()
    }

    private func refreshUndo() {
        let ours = undoSerial == FileUndo.serial && trashed.contains { $0.gone && !$0.back && $0.polls > 0 }
        undoTitle = ours && undoManager?.canUndo == true ? undoManager?.undoMenuItemTitle : nil
    }

    /// The watch stops with the window; this starts it again when the window comes back.
    func resumeWatch() { startWatch() }

    /// Compares the trashed items with the disk: one that is gone leaves the map, one that came
    /// back (Undo, a restore in Finder) returns to it; the counts under the toolbar follow.
    /// `onDisk` says for each followed path whether it exists; it was asked off the main thread (a
    /// slow share must not freeze the window). A path it does not know is left for the next poll.
    private func reconcile(_ onDisk: [[String]: Bool]) {
        var changed = false
        for i in trashed.indices.reversed() where trashed[i].followed {
            guard let exists = onDisk[trashed[i].path] else { continue }
            trashed[i].polls -= 1
            if trashed[i].back {
                // Put back by Undo and gone again (Redo, or deleted since): it leaves the map again.
                guard !exists else { continue }
                trashed[i].back = false
                trashed[i].polls = SpaceMapModel.followPolls
                if tree.remove(at: trashed[i].path) != nil { changed = true }
                continue
            }
            guard exists else { continue }
            // Already in the map (the scan found it again) counts as back.
            if tree.root.node(at: trashed[i].path) == nil {
                if tree.insert(trashed[i].node, under: Array(trashed[i].path.dropLast())) { changed = true }
                // While the scan runs, a folder that is not in the snapshot yet will be found by it.
                else if state != .scanning { needsScan = true; trashed.remove(at: i); continue }
            }
            trashed[i].back = true
            trashed[i].polls = SpaceMapModel.followPolls
        }
        if changed {
            version += 1
            if case .item(let path)? = selection, tree.root.node(at: path) == nil { selection = nil }
        }
        refreshUndo()
    }

    private func startWatch() {
        guard watch == nil, trashed.contains(where: \.followed) else { return }
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                let asked = self.trashed.filter(\.followed).map { (path: $0.path, url: self.url(of: $0.path)) }
                let onDisk = await Task.detached {
                    var found: [[String]: Bool] = [:]
                    for item in asked { found[item.path] = FileManager.default.fileExists(atPath: item.url.path) }
                    return found
                }.value
                guard !Task.isCancelled else { return }
                self.reconcile(onDisk)
                if !self.trashed.contains(where: \.followed) {
                    self.watch = nil
                    // Following is over: an Undo button left from before must not stay.
                    self.refreshUndo()
                    return
                }
            }
        }
    }

    /// The folder shown: the one chosen, or the nearest one that still exists in the newest snapshot.
    var currentFolder: [String] {
        var path = folder
        while !path.isEmpty, tree.root.node(at: path)?.isDirectory != true { path.removeLast() }
        return path
    }

    var currentNode: DiskNode { tree.root.node(at: currentFolder) ?? tree.root }

    /// Shows another folder, with a short fade (not with Reduce Motion).
    func open(_ path: [String]) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            folder = path
            selection = nil
            hoverCard = nil
            hoverTile = nil
        }
    }

    func up() { if !currentFolder.isEmpty { open(Array(currentFolder.dropLast())) } }

    func select(_ selection: Selection?) { self.selection = selection }

    /// One line of the table beside the map: an item of the folder shown, largest first.
    struct Row: Identifiable, Equatable {
        var id: Selection { selection }
        let name: String
        let allocated: Int64
        let share: Double
        /// Same colour as the card in the map; nil is grey.
        let colorIndex: Int?
        /// Size relative to the largest item, for the bar under the row.
        let relative: Double
        let isDirectory: Bool
        let isSmallerItems: Bool
        let items: Int
        let selection: Selection
    }

    /// The largest items of the folder shown (the map draws the same ones, in the same order and
    /// colours), for the table.
    func rows(limit: Int = 200) -> [Row] {
        let path = currentFolder
        let node = currentNode
        let total = max(1, node.allocated)
        let items = TreemapLayout.ordered(node.children).filter { $0.allocated > 0 || $0.isSmallerItems }
        let largest = max(1, items.map(\.allocated).max() ?? 1)
        let colors = TreemapLayout.colorIndexes(items)
        return items.prefix(limit).enumerated().map { index, child in
            let color = colors[index]
            return Row(name: child.name, allocated: child.allocated, share: Double(child.allocated) / Double(total),
                       colorIndex: color, relative: Double(child.allocated) / Double(largest), isDirectory: child.isDirectory,
                       isSmallerItems: child.isSmallerItems, items: child.items,
                       selection: child.isSmallerItems ? .smaller(path) : .item(path + [child.name]))
        }
    }

    /// Cards for the folder shown. The layout is computed again only when the scan, the folder or
    /// the window size changed, not on every redraw (selection, hover).
    func cards(in size: CGSize) -> [TreemapCard] {
        let path = currentFolder
        if let c = cache, c.version == version, c.folder == path, c.size == size { return c.cards }
        let cards = TreemapLayout.cards(for: currentNode, in: CGRect(origin: .zero, size: size))
        cache = (version, path, size, cards)
        return cards
    }

    func selection(of card: TreemapCard) -> Selection {
        card.isSmallerItems ? .smaller(currentFolder) : .item(currentFolder + card.path)
    }

    func selection(of tile: TreemapTile) -> Selection {
        tile.isSmallerItems ? .smaller(currentFolder + tile.path) : .item(currentFolder + tile.path)
    }

    /// The item of the folder shown that a selection is, or is inside: what the list highlights.
    func cardLevel(_ selection: Selection?) -> Selection? {
        let folder = currentFolder
        switch selection {
        case .item(let path)?:
            return path.count > folder.count && path.starts(with: folder) ? .item(Array(path.prefix(folder.count + 1))) : nil
        case .smaller(let path)?:
            if path == folder { return .smaller(folder) }
            return path.count > folder.count && path.starts(with: folder) ? .item(Array(path.prefix(folder.count + 1))) : nil
        case nil:
            return nil
        }
    }

    /// A click on a card, its header or a piece: a folder opens, a file or "smaller items" is selected.
    func activate(_ hit: TreemapHit?, in cards: [TreemapCard]) {
        switch hit {
        case .card(let c)?, .header(let c)?:
            let card = cards[c]
            if card.isDirectory, !card.isSmallerItems { open(currentFolder + card.path) } else { select(selection(of: card)) }
        case .tile(let c, let t)?:
            let tile = cards[c].tiles[t]
            if tile.isDirectory, !tile.isSmallerItems { open(currentFolder + tile.path) } else { select(selection(of: tile)) }
        case nil:
            select(nil)
        }
    }

    /// A click on a line of the list: the same as on the card.
    func activate(_ row: Row) {
        if row.isDirectory, !row.isSmallerItems, case .item(let path) = row.selection { open(path) } else { select(row.selection) }
    }

    /// What the line under the map says: where the selected item is and what it takes.
    var selectionText: String {
        func size(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
        func location(_ path: [String]) -> String {
            path.reduce(root) { $0.appendingPathComponent($1) }.path
        }
        switch selection {
        case .item(let path)?:
            if let node = tree.root.node(at: path) { return "\(location(path))  ·  \(size(node.allocated))" }
        case .smaller(let path)?:
            if let node = tree.root.node(at: path)?.children.first(where: \.isSmallerItems) {
                return String(localized: "Smaller items: \(node.items)") + "  ·  " + size(node.allocated)
            }
        case nil:
            break
        }
        return "\(location(currentFolder))  ·  \(size(currentNode.allocated))"
    }
}

/// The seven colours of the first seven items of a folder, in a fixed order, from the system's
/// own colours so they follow the light and dark look; everything after is grey.
enum SpacePalette {
    static let colors: [Color] = [.blue, .orange, .teal, .yellow, .pink, .green, .purple]
    static func color(_ index: Int?) -> Color { index.map { colors[$0 % colors.count] } ?? .gray }
    static func symbol(isDirectory: Bool, isSmallerItems: Bool) -> String {
        isSmallerItems ? "ellipsis.circle" : isDirectory ? "folder.fill" : "doc.fill"
    }
}

/// What the space map window shows: the header with the path and controls, then the map beside the list.
struct SpaceMapWindow: View {
    @StateObject private var model: SpaceMapModel
    @State private var hasFullDiskAccess = FileAccess.hasFullDiskAccess
    /// The access notice was closed; it comes back with the next scan if folders are still unreadable.
    @State private var noticeClosed = false
    /// The window's width, from which the header's width is worked out (the toolbar item does not stretch by itself).
    @State private var windowWidth: CGFloat = 900
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(root: URL) { _model = StateObject(wrappedValue: SpaceMapModel(root: root)) }

    var body: some View {
        VStack(spacing: 8) {
            if model.needsScan { rescanNotice }
            if !model.tree.unreadable.isEmpty, !noticeClosed { accessNotice }
            HStack(spacing: 12) {
                SpaceMapView(model: model)
                SpaceMapTable(model: model)
                    .frame(width: 300)
            }
            Text(verbatim: model.selectionText)
                .font(.callout).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(12)
        .background(SpaceMapWindowTag(escape: { model.up() }))
        .frame(minWidth: 760, minHeight: 360)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
        // The path is in the header, so the title would only repeat it.
        .toolbar(removing: .title)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                // The same glass capsules as the browser window's header.
                GlassEffectContainer(spacing: HeaderBar<EmptyView>.gap) {
                    SpaceMapHeader(model: model, width: max(420, windowWidth - 130))
                }
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .navigationTitle(Text("Space map of \(model.tree.root.name)"))
        .onAppear { model.startOnce(); model.resumeWatch() }
        .onChange(of: reduceMotion, initial: true) { _, now in model.reduceMotion = now }
        .onDisappear { model.close() }
        .onChange(of: model.state) { _, state in if state == .scanning { noticeClosed = false } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            hasFullDiskAccess = FileAccess.hasFullDiskAccess
        }
    }

    /// An item came back from the Trash into a folder the map no longer has.
    private var rescanNotice: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.clockwise.circle.fill").foregroundStyle(.orange).font(.title3)
            Text(model.trashRefused ?? String(localized: "Items were put back that the map cannot place. Scan again to include them."))
                .font(.callout)
            Spacer(minLength: 0)
            if model.state != .scanning { Button("Scan Again") { model.start() } }
        }
        .padding(10)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }

    /// Folders the scan could not open. Without Full Disk Access the way out is the system's
    /// setting; the app cannot turn it on itself, and the folders count only after a new scan.
    /// With it on, what stays closed is the system's own (SIP) and that is normal: no new request.
    private var accessNotice: some View {
        let missing = model.tree.unreadable.count
        let systemOnly = hasFullDiskAccess && model.hadFullDiskAccess
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: systemOnly ? "info.circle.fill" : "lock.fill")
                .foregroundStyle(.orange).font(.title3)
            VStack(alignment: .leading, spacing: 4) {
                if systemOnly {
                    Text("System folders cannot be read")
                        .fontWeight(.semibold)
                    Text("\(missing) system folders are closed even to apps with Full Disk Access. That is normal: macOS protects them, and they are not counted in the map.")
                        .foregroundStyle(.secondary)
                } else if hasFullDiskAccess {
                    Text("Some folders could not be read")
                        .fontWeight(.semibold)
                    Text("Full Disk Access is on, but \(missing) folders still cannot be read. If you turned it on after this scan began, scan again to include them.")
                        .foregroundStyle(.secondary)
                    if model.state != .scanning { Button("Scan Again") { model.start() } }
                } else {
                    Text("Some folders could not be read")
                        .fontWeight(.semibold)
                    Text("macOS keeps \(missing) of them closed to Bamboo Files, so the map is smaller than your disk. Bamboo Files cannot allow itself in: turn it on in System Settings > Privacy & Security > Full Disk Access (macOS may ask you to reopen Bamboo Files), then scan again. The map does not add them by itself.")
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("Open System Settings") { FileAccess.openSettings() }
                        if model.state != .scanning { Button("Scan Again") { model.start() } }
                    }
                }
            }
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button { noticeClosed = true } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Close"))
        }
        .padding(10)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// The window header of the space map, built from the browser header's parts: Up in a glass
/// capsule, the path as arrow pieces in a glass capsule, and the counts and scan controls in one more.
struct SpaceMapHeader: View {
    /// The look of the path.
    @ObservedObject private var settings = Settings.shared
    @ObservedObject var model: SpaceMapModel
    var width: CGFloat

    private var gap: CGFloat { HeaderBar<EmptyView>.gap }

    var body: some View {
        HStack(spacing: gap) {
            Button { model.up() } label: { Label("Up", systemImage: "arrow.up") }
                .disabled(model.currentFolder.isEmpty)
                .help("Enclosing folder")
                .accessibilityLabel(String(localized: "Up"))
                .labelStyle(.iconOnly)
                .font(.system(size: HeaderBar<EmptyView>.iconSize, weight: .regular))
                .buttonStyle(HeaderIconButtonStyle())
                .headerCapsule()
            path
                .frame(maxWidth: .infinity)
                .frame(height: HeaderBar<EmptyView>.height)
                .clipShape(Capsule())
                .glassEffect(.regular, in: Capsule())
            controls
                .headerCapsule()
        }
        .frame(width: width, alignment: .leading)
    }

    /// The folders from the top of the scan to the one shown, as the browser's path bar draws them.
    private var path: some View {
        let parts = [model.tree.root.name] + model.currentFolder, look = settings.pathLook
        return GeometryReader { geo in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: look.spacing) {
                    ForEach(parts.indices, id: \.self) { index in
                        PathCrumb(name: parts[index], help: model.url(of: Array(model.currentFolder.prefix(index))).path,
                                  look: look, isFirst: index == 0, isCurrent: index == parts.count - 1) {
                            model.open(Array(model.currentFolder.prefix(index)))
                        }
                        .zIndex(Double(parts.count - index))
                    }
                }
                // The last piece keeps clear of the capsule's round end.
                .padding(.trailing, 12)
                // A short path starts at the left; only a path wider than the bar scrolls to its end
                // (the trailing anchor would push a short one against the right edge).
                .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .leading)
            }
            .defaultScrollAnchor(.trailing)
        }
        .frame(height: HeaderBar<EmptyView>.height)
    }

    private var controls: some View {
        HStack(spacing: 6) {
            if let title = model.undoTitle {
                Button(title) { model.undoTrash() }
                    .keyboardShortcut("z")
                    .buttonStyle(.plain)
                    .padding(.horizontal, 8)
            }
            if width > 640 {
                VStack(alignment: .trailing, spacing: 0) {
                    Text("Files: \(model.tree.files)")
                    Text("Folders: \(model.tree.folders)")
                }
                .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                .padding(.leading, 8)
            }
            switch model.state {
            case .scanning:
                ProgressView().controlSize(.small).padding(.leading, 4)
                Button { model.stop() } label: { Label("Stop", systemImage: "stop.fill") }
                    .help("Stop")
                    .labelStyle(.iconOnly)
                    .font(.system(size: HeaderBar<EmptyView>.iconSize, weight: .regular))
                    .buttonStyle(HeaderIconButtonStyle())
            case .done, .stopped:
                Button { model.start() } label: { Label("Scan Again", systemImage: "arrow.clockwise") }
                    .help("Scan Again")
                    .labelStyle(.iconOnly)
                    .font(.system(size: HeaderBar<EmptyView>.iconSize, weight: .regular))
                    .buttonStyle(HeaderIconButtonStyle())
            }
        }
    }
}

/// The items of the folder shown as a list, the same data, order and colours as the map: name,
/// size and share in aligned columns, a bar under each. A click opens a folder or selects a file,
/// as on the map; the mouse over a line lights the card on the map and the other way round.
struct SpaceMapTable: View {
    @ObservedObject var model: SpaceMapModel
    private let sizeWidth: CGFloat = 70
    private let shareWidth: CGFloat = 44

    var body: some View {
        let rows = model.rows()
        let selected = model.cardLevel(model.selection)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Name").frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 24)
                Text("Size").frame(width: sizeWidth, alignment: .trailing)
                Text("Share").frame(width: shareWidth, alignment: .trailing)
            }
            .font(.caption).foregroundStyle(.secondary)
            .padding(.horizontal, 8).padding(.bottom, 4)
            .accessibilityHidden(true)
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(rows) { row in line(row, selected: selected == row.selection) }
                }
            }
            .accessibilityLabel(Text("Largest items in \(model.currentNode.name)"))
        }
    }

    private func line(_ row: SpaceMapModel.Row, selected: Bool) -> some View {
        let hovering = model.hoverCard == row.selection
        let color = SpacePalette.color(row.colorIndex)
        return VStack(spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: SpacePalette.symbol(isDirectory: row.isDirectory, isSmallerItems: row.isSmallerItems))
                    .foregroundStyle(color).frame(width: 16)
                Group {
                    if row.isSmallerItems { Text("Smaller items: \(row.items)") } else { Text(verbatim: row.name) }
                }
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: ByteCountFormatter.string(fromByteCount: row.allocated, countStyle: .file))
                    .monospacedDigit().foregroundStyle(.secondary).frame(width: sizeWidth, alignment: .trailing)
                Text(verbatim: percent(row))
                    .monospacedDigit().foregroundStyle(.secondary).frame(width: shareWidth, alignment: .trailing)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill(color.opacity(0.75)).frame(width: max(2, geo.size.width * row.relative))
                }
            }
            .frame(height: 3)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(Color.bambooTint.opacity(selected ? 0.42 : hovering ? 0.16 : 0), in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { model.hoverCard = row.selection; model.hoverTile = nil }
            else if model.hoverCard == row.selection { model.hoverCard = nil }
        }
        .onTapGesture { model.activate(row) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label(of: row))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.select(row.selection) }
        .accessibilityAction(named: Text("Open")) { model.activate(row) }
    }

    private func percent(_ row: SpaceMapModel.Row) -> String {
        row.share.formatted(.percent.precision(.fractionLength(row.share < 0.1 ? 1 : 0)))
    }

    private func label(of row: SpaceMapModel.Row) -> Text {
        let size = ByteCountFormatter.string(fromByteCount: row.allocated, countStyle: .file)
        let share = percent(row)
        if row.isSmallerItems { return Text(verbatim: [String(localized: "Smaller items: \(row.items)"), size, share].joined(separator: ", ")) }
        let parts = row.isDirectory ? [row.name, String(localized: "Folder"), size, share] : [row.name, size, share]
        return Text(verbatim: parts.joined(separator: ", "))
    }
}

/// Fits a text to a width by cutting it and adding "…", measured with the system font.
private enum MapText {
    static func fit(_ text: String, font: NSFont, width: CGFloat) -> String {
        func w(_ s: String) -> CGFloat { (s as NSString).size(withAttributes: [.font: font]).width }
        if width <= 0 { return "" }
        if w(text) <= width { return text }
        var low = 0, high = text.count
        while low < high {
            let mid = (low + high + 1) / 2
            if w(String(text.prefix(mid)) + "…") <= width { low = mid } else { high = mid - 1 }
        }
        return low == 0 ? "" : String(text.prefix(low)) + "…"
    }
    static func width(_ text: String, font: NSFont) -> CGFloat { (text as NSString).size(withAttributes: [.font: font]).width }
}

/// The space map: one Canvas with a card per item of the folder shown, area = what it takes on
/// disk. A card has a header (icon, name, size) and, for a folder, its direct contents as pieces.
/// A click opens a folder or selects a file, anywhere on the card; the mouse over a piece shows a
/// bubble with its details and lights the card and its line in the list.
struct SpaceMapView: View {
    @ObservedObject var model: SpaceMapModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    /// Where the mouse is, for the bubble. A reference the map does not observe: only the bubble
    /// view does, so moving the mouse does not draw the map again.
    @State private var pointer = MapPointer()

    private static let titleFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
    private static let smallFont = NSFont.systemFont(ofSize: 11)

    var body: some View {
        // A new view for each folder, so opening one fades the old map out and the new one in.
        ZStack {
            GeometryReader { geo in
                let size = CGSize(width: geo.size.width.rounded(.down), height: geo.size.height.rounded(.down))
                let cards = model.cards(in: size)
                ZStack(alignment: .topLeading) {
                    Canvas { context, _ in draw(cards, in: &context) }
                        .contentShape(Rectangle())
                        .overlay(MapContextMenu { point in
                            guard let hit = TreemapLayout.hit(cards, at: point) else { return nil }
                            let target: SpaceMapModel.Selection
                            switch hit {
                            case .card(let c), .header(let c): target = model.selection(of: cards[c])
                            case .tile(let c, let t): target = model.selection(of: cards[c].tiles[t])
                            }
                            guard case .item(let path) = target else { return nil }
                            model.select(target)
                            return FileActions.nsMenu(menu(for: path))
                        })
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let point): hover(at: point, in: cards)
                            case .ended: hover(at: nil, in: cards)
                            }
                        }
                        .gesture(SpatialTapGesture().onEnded { model.activate(TreemapLayout.hit(cards, at: $0.location), in: cards) })
                    SpaceMapBubble(model: model, pointer: pointer, cards: cards, size: size)
                }
                // The cards changed (scan, Move to Trash, window size): what is under the mouse may be another item.
                .onChange(of: cards) { _, now in
                    if let point = pointer.point { hover(at: point, in: now) }
                }
                // A folder was opened under a still mouse: the bubble shows, so the card must light up too.
                .onAppear {
                    if let point = pointer.point { hover(at: point, in: cards) }
                }
            }
            .accessibilityLabel(Text("Space map of \(model.tree.root.name)"))
        }
        .id(model.currentFolder)
        .transition(.opacity)
    }

    // MARK: Hover

    private func hover(at point: CGPoint?, in cards: [TreemapCard]) {
        // The bubble works out its own hit from the point and the current cards.
        if pointer.point != point { pointer.point = point }
        guard let point, let hit = TreemapLayout.hit(cards, at: point) else {
            if model.hoverCard != nil { model.hoverCard = nil }
            if model.hoverTile != nil { model.hoverTile = nil }
            return
        }
        let card: Int, tile: SpaceMapModel.Selection?
        switch hit {
        case .card(let c), .header(let c): card = c; tile = nil
        case .tile(let c, let t): card = c; tile = model.selection(of: cards[c].tiles[t])
        }
        let cardSel = model.selection(of: cards[card])
        if model.hoverCard != cardSel { model.hoverCard = cardSel }
        if model.hoverTile != tile { model.hoverTile = tile }
    }

    /// The commands for one item of the map.
    private func menu(for path: [String]) -> [FileAction] {
        let url = model.url(of: path)
        var list = [FileAction(title: String(localized: "Show in Enclosing Folder"), symbol: "arrow.turn.down.right") {
            SpaceMapReveal.reveal(url)
        }]
        list.append(FileAction(title: String(localized: "Show in Finder"), symbol: "folder") { NSWorkspace.shared.activateFileViewerSelecting([url]) })
        if !path.isEmpty {
            list.append(.separator)
            list.append(FileAction(title: String(localized: "Move to Trash"), symbol: "trash") { model.moveToTrash(path) })
        }
        return list
    }

    // MARK: Drawing

    /// How strongly a colour shows on the neutral card: calm by default, stronger with Increase Contrast.
    private var tintAlpha: Double { (scheme == .dark ? 0.42 : 0.32) + (contrast == .increased ? 0.18 : 0) }

    private func draw(_ cards: [TreemapCard], in context: inout GraphicsContext) {
        let selected = model.cardLevel(model.selection)
        for card in cards {
            let cardSel = model.selection(of: card)
            let color = SpacePalette.color(card.colorIndex)
            let shape = Path(roundedRect: card.rect, cornerRadius: TreemapMetrics.cardRadius, style: .continuous)
            let solid = card.tiles.isEmpty
            // A folder with pieces is a neutral card with colour only inside; a file, or a folder
            // too small for pieces, is coloured as a whole.
            context.fill(shape, with: .color(solid ? color.opacity(tintAlpha) : Color(nsColor: .quaternaryLabelColor)))
            if contrast == .increased { context.stroke(shape, with: .color(.primary.opacity(0.4)), lineWidth: 1) }
            for tile in card.tiles { drawTile(tile, color: color, in: &context) }
            if model.hoverCard == cardSel { context.fill(shape, with: .color(Color.bambooTint.opacity(0.16))) }
            if selected == cardSel, model.selection == cardSel {
                context.fill(shape, with: .color(Color.bambooTint.opacity(0.42)))
                context.stroke(Path(roundedRect: card.rect.insetBy(dx: 1, dy: 1), cornerRadius: TreemapMetrics.cardRadius - 1, style: .continuous),
                               with: .color(.primary), lineWidth: 2)
            }
            drawHeader(card, color: color, in: &context)
        }
        // A selected or hovered piece: drawn last so its outline is not covered by a neighbour.
        for card in cards {
            for tile in card.tiles {
                let sel = model.selection(of: tile)
                let shape = Path(roundedRect: tile.rect, cornerRadius: TreemapMetrics.pieceRadius, style: .continuous)
                if model.hoverTile == sel { context.fill(shape, with: .color(Color.bambooTint.opacity(0.16))); context.stroke(shape, with: .color(.primary.opacity(0.6)), lineWidth: 1) }
                if model.selection == sel {
                    context.fill(shape, with: .color(Color.bambooTint.opacity(0.42)))
                    context.stroke(Path(roundedRect: tile.rect.insetBy(dx: 1, dy: 1), cornerRadius: max(0, TreemapMetrics.pieceRadius - 1), style: .continuous),
                                   with: .color(.primary), lineWidth: 2)
                }
            }
        }
    }

    private func drawHeader(_ card: TreemapCard, color: Color, in context: inout GraphicsContext) {
        let h = card.header
        guard !h.isEmpty else { return }
        let size = ByteCountFormatter.string(fromByteCount: card.allocated, countStyle: .file)
        let name = card.isSmallerItems ? String(localized: "Smaller items: \(card.items)") : card.name
        let symbol = SpacePalette.symbol(isDirectory: card.isDirectory, isSmallerItems: card.isSmallerItems)
        let midY = h.midY
        var textX = h.minX + 9
        if h.width >= 70 {
            var icon = context.resolve(Image(systemName: symbol))
            let tint: Color = card.tiles.isEmpty ? .primary : color
            icon.shading = .color(tint)
            context.draw(icon, at: CGPoint(x: textX + 7, y: midY), anchor: .center)
            textX += 20
        }
        var right = h.maxX - 9
        if h.width >= 120 {
            let sizeWidth = MapText.width(size, font: Self.smallFont)
            let text = Text(verbatim: size).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
            context.draw(context.resolve(text), at: CGPoint(x: right, y: midY), anchor: .trailing)
            right -= sizeWidth + 8
        }
        let shown = MapText.fit(name, font: Self.titleFont, width: right - textX)
        guard !shown.isEmpty else { return }
        context.draw(context.resolve(Text(verbatim: shown).font(.system(size: 12, weight: .semibold)).foregroundStyle(.primary)),
                     at: CGPoint(x: textX, y: midY), anchor: .leading)
        // How much the folder holds, in small grey type, when the header has room left.
        if card.isDirectory, !card.isSmallerItems, card.fileCount + card.folderCount > 0 {
            let counts = [card.folderCount > 0 ? String(localized: "\(card.folderCount) folders") : nil,
                          card.fileCount > 0 ? String(localized: "\(card.fileCount) files") : nil].compactMap { $0 }.joined(separator: ", ")
            let used = MapText.width(shown, font: Self.titleFont)
            let room = right - textX - used - 10
            if shown == name, room >= MapText.width(counts, font: Self.smallFont) {
                context.draw(context.resolve(Text(verbatim: counts).font(.system(size: 11)).foregroundStyle(.secondary)),
                             at: CGPoint(x: textX + used + 10, y: midY), anchor: .leading)
            }
        }
    }

    private func drawTile(_ tile: TreemapTile, color: Color, in context: inout GraphicsContext) {
        let r = tile.rect
        let shape = Path(roundedRect: r, cornerRadius: TreemapMetrics.pieceRadius, style: .continuous)
        context.fill(shape, with: .color((tile.isSmallerItems ? Color.gray : color).opacity(tintAlpha)))
        if contrast == .increased { context.stroke(shape, with: .color(.primary.opacity(0.4)), lineWidth: 0.5) }
        // A piece too small for a label has none; the bubble tells what it is.
        guard r.width >= 48, r.height >= 20 else { return }
        let name = tile.isSmallerItems ? String(localized: "Smaller items: \(tile.items)") : tile.name
        let shown = MapText.fit(name, font: Self.smallFont, width: r.width - 12)
        guard !shown.isEmpty else { return }
        let twoLines = r.width >= 60 && r.height >= 38
        let title = Text(verbatim: shown).font(.system(size: 11)).foregroundStyle(.primary)
        context.draw(context.resolve(title), at: CGPoint(x: r.minX + 6, y: r.minY + (twoLines ? 6 : r.height / 2)), anchor: twoLines ? .topLeading : .leading)
        if twoLines {
            let size = ByteCountFormatter.string(fromByteCount: tile.allocated, countStyle: .file)
            context.draw(context.resolve(Text(verbatim: size).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)),
                         at: CGPoint(x: r.minX + 6, y: r.minY + 21), anchor: .topLeading)
        }
    }
}

/// The mouse position over the map. Not observed by the map itself.
@MainActor
final class MapPointer: ObservableObject {
    @Published var point: CGPoint?
}

/// The bubble beside the mouse: what is under the point now, worked out from the current cards,
/// so it cannot point at an item that is gone. Its own view, so only it changes with the mouse.
private struct SpaceMapBubble: View {
    @ObservedObject var model: SpaceMapModel
    @ObservedObject var pointer: MapPointer
    var cards: [TreemapCard]
    var size: CGSize

    var body: some View {
        if let at = pointer.point, let hit = TreemapLayout.hit(cards, at: at), let info = bubble(for: hit) {
            bubbleView(info)
                .offset(x: min(at.x + 14, max(0, size.width - 260)),
                        y: at.y + 96 > size.height ? max(0, at.y - 90) : at.y + 18)
                .allowsHitTesting(false)
        }
    }

    private struct Info {
        var title: String
        var location: String?
        var size: Int64
        var share: Double
    }

    private func bubble(for hit: TreemapHit) -> Info? {
        let total = Double(max(1, model.currentNode.allocated))
        func place(_ path: [String]) -> String? {
            let parent = Array(path.dropLast())
            return model.url(of: parent).path
        }
        switch hit {
        case .card(let c), .header(let c):
            let card = cards[c]
            if card.isSmallerItems {
                return Info(title: String(localized: "Smaller items: \(card.items)"), location: model.url(of: model.currentFolder).path,
                              size: card.allocated, share: Double(card.allocated) / total)
            }
            return Info(title: card.name, location: place(model.currentFolder + card.path), size: card.allocated,
                          share: Double(card.allocated) / total)
        case .tile(let c, let t):
            let tile = cards[c].tiles[t]
            if tile.isSmallerItems {
                return Info(title: String(localized: "Smaller items: \(tile.items)"), location: model.url(of: model.currentFolder + tile.path).path,
                              size: tile.allocated, share: Double(tile.allocated) / total)
            }
            return Info(title: tile.name, location: place(model.currentFolder + tile.path), size: tile.allocated,
                          share: Double(tile.allocated) / total)
        }
    }

    private func bubbleView(_ info: Info) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: info.title).fontWeight(.semibold).lineLimit(2).truncationMode(.middle)
            if let location = info.location {
                Text(verbatim: location).font(.caption).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
            }
            HStack {
                Text(verbatim: ByteCountFormatter.string(fromByteCount: info.size, countStyle: .file))
                Spacer(minLength: 12)
                Text(verbatim: info.share.formatted(.percent.precision(.fractionLength(info.share < 0.1 ? 1 : 0)))).foregroundStyle(.secondary)
            }
            .monospacedDigit()
        }
        .font(.callout)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(width: 240, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.15)))
        .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
    }
}

/// Opens space map windows from the places that have no window of their own to ask (context
/// menus of the list); a browser window gives its `openWindow` here.
@MainActor
enum SpaceMapLauncher {
    static var open: ((URL) -> Void)?
    static func show(_ folder: URL) { open?(folder) }
}

/// Reveal in Bamboo: the active pane of the front browser window goes to the folder and selects the item.
@MainActor
enum SpaceMapReveal {
    static func reveal(_ url: URL) {
        let window = NSApp.orderedWindows.first { NavigationGestures.isBrowser($0) }
        guard let window, let model = NavigationGestures.windowModel(for: window) else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return
        }
        let item = url.normalized
        // The item or its folder may be gone since the scan: go to the nearest one that exists.
        var folder = item.deletingLastPathComponent().normalized
        let fm = FileManager.default
        while folder.path != "/", !fm.fileExists(atPath: folder.path) { folder = folder.deletingLastPathComponent().normalized }
        guard fm.fileExists(atPath: folder.path) else {
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return
        }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        model.activeTab.go(to: folder)
        model.activeTab.selection = fm.fileExists(atPath: item.path) ? [item] : []
    }
}

/// Tells `FileUndo` which window is a space map, and gives it Escape (one folder up).
private struct SpaceMapWindowTag: NSViewRepresentable {
    var escape: @MainActor () -> Void

    func makeNSView(context: Context) -> Tag { Tag() }
    func updateNSView(_ view: Tag, context: Context) { view.escape = escape }

    final class Tag: NSView {
        var escape: @MainActor () -> Void = {}
        private var escapeUp: EscapeUp?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            escapeUp?.stop(); escapeUp = nil
            guard let window else { return }
            MainActor.assumeIsolated {
                FileUndo.mapWindows.add(window)
                // Esc goes up one folder, as the Up button does, whatever has the focus: the
                // hidden-button shortcut that was here never fired.
                escapeUp = EscapeUp(window: window) { [weak self] in self?.escape() }
            }
        }
    }
}

/// Catches the right click (or Control-click) on the map and asks for a menu at that point; the
/// left click goes through to the map.
private struct MapContextMenu: NSViewRepresentable {
    var menu: @MainActor (CGPoint) -> NSMenu?

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) { view.menuAt = menu }

    final class Catcher: NSView {
        var menuAt: @MainActor (CGPoint) -> NSMenu? = { _ in nil }
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent else { return nil }
            let secondary = event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
            return secondary ? super.hitTest(point) : nil
        }
        override func menu(for event: NSEvent) -> NSMenu? {
            let point = convert(event.locationInWindow, from: nil)
            return menuAt(point)
        }
    }
}
