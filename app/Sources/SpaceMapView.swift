import SwiftUI

extension SpaceGroup {
    var color: Color {
        switch self {
        case .media: return .pink
        case .documents: return .blue
        case .apps: return .green
        case .archives: return .orange
        case .other: return .gray
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .media: return "Media"
        case .documents: return "Documents"
        case .apps: return "Apps"
        case .archives: return "Archives"
        case .other: return "Other"
        }
    }
}

/// One space map window's state: the growing scan, the folder shown and what is selected.
@MainActor
final class SpaceMapModel: ObservableObject {
    enum State { case scanning, done, stopped }
    enum Selection: Equatable {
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
    private static let followPolls = 120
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
    private var task: Task<Void, Never>?
    private var started = false
    /// Counts snapshots, so a cached layout knows when it is out of date.
    private var version = 0
    private var cache: (version: Int, folder: [String], size: CGSize, tiles: [TreemapTile])?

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
        let url = root
        task = Task { [weak self] in
            for await snapshot in DiskTree.scan(url) {
                guard let self, !Task.isCancelled else { return }
                var snapshot = snapshot
                // The walk may have counted an item that was moved to the Trash meanwhile.
                for item in self.trashed where item.gone && !item.back { _ = snapshot.root.remove(at: item.path) }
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
            return
        }
        if tree.root.remove(at: path) != nil {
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
    /// back (Undo, a restore in Finder) returns to it. The counts under the toolbar are what the
    /// scan found and stay as they were.
    private func reconcile() {
        var changed = false
        for i in trashed.indices.reversed() where trashed[i].followed {
            trashed[i].polls -= 1
            let exists = FileManager.default.fileExists(atPath: url(of: trashed[i].path).path)
            if trashed[i].back {
                // Put back by Undo and gone again (Redo, or deleted since): it leaves the map again.
                guard !exists else { continue }
                trashed[i].back = false
                trashed[i].polls = SpaceMapModel.followPolls
                if tree.root.remove(at: trashed[i].path) != nil { changed = true }
                continue
            }
            guard exists else { continue }
            // Already in the map (the scan found it again) counts as back.
            if tree.root.node(at: trashed[i].path) == nil {
                if tree.root.insert(trashed[i].node, under: Array(trashed[i].path.dropLast())) { changed = true }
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
                self.reconcile()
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

    func open(_ path: [String]) {
        folder = path
        selection = nil
    }

    func up() { if !currentFolder.isEmpty { open(Array(currentFolder.dropLast())) } }

    func select(_ selection: Selection?) { self.selection = selection }

    /// One line of the table beside the map: an item of the folder shown, largest first.
    struct Row: Identifiable, Equatable {
        let id: Int
        let name: String
        let allocated: Int64
        let share: Double
        let group: SpaceGroup
        let isDirectory: Bool
        let isSmallerItems: Bool
        let items: Int
        let selection: Selection
    }

    /// The largest items of the folder shown (the map draws the same ones), for the table.
    func rows(limit: Int = 200) -> [Row] {
        let path = currentFolder
        let node = currentNode
        let total = max(1, node.allocated)
        return node.children.prefix(limit).enumerated().map { index, child in
            Row(id: index, name: child.name, allocated: child.allocated, share: Double(child.allocated) / Double(total),
                group: child.isDirectory ? .other : .of(fileName: child.name), isDirectory: child.isDirectory,
                isSmallerItems: child.isSmallerItems, items: child.items,
                selection: child.isSmallerItems ? .smaller(path) : .item(path + [child.name]))
        }
    }

    /// Tiles for the folder shown. The layout is computed again only when the scan, the folder or
    /// the window size changed, not on every redraw (selection, hover).
    func tiles(in size: CGSize) -> [TreemapTile] {
        let path = currentFolder
        if let c = cache, c.version == version, c.folder == path, c.size == size { return c.tiles }
        let tiles = TreemapLayout.tiles(for: currentNode, in: CGRect(origin: .zero, size: size))
        cache = (version, path, size, tiles)
        return tiles
    }

    func fullPath(of tile: TreemapTile) -> [String] { currentFolder + tile.path }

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

/// What the space map window shows: path and controls above, the map, then the legend.
struct SpaceMapWindow: View {
    @StateObject private var model: SpaceMapModel
    @State private var hasFullDiskAccess = FileAccess.hasFullDiskAccess
    /// The access notice was closed; it comes back with the next scan if folders are still unreadable.
    @State private var noticeClosed = false

    init(root: URL) { _model = StateObject(wrappedValue: SpaceMapModel(root: root)) }

    var body: some View {
        VStack(spacing: 8) {
            toolbar
            if model.needsScan { rescanNotice }
            if !model.tree.unreadable.isEmpty, !noticeClosed { accessNotice }
            HStack(spacing: 10) {
                SpaceMapView(model: model)
                SpaceMapTable(model: model)
                    .frame(width: 250)
            }
            Text(verbatim: model.selectionText)
                .font(.callout).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(12)
        .frame(minWidth: 760, minHeight: 360)
        .navigationTitle(Text("Space map of \(model.tree.root.name)"))
        .onAppear { model.startOnce(); model.resumeWatch() }
        .onDisappear { model.close() }
        .onChange(of: model.state) { _, state in if state == .scanning { noticeClosed = false } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            hasFullDiskAccess = FileAccess.hasFullDiskAccess
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Button { model.up() } label: { Label("Up", systemImage: "arrow.up") }
                // Esc goes up one folder, as the Up button does.
                .keyboardShortcut(.cancelAction)
                .disabled(model.currentFolder.isEmpty)
            breadcrumbs
            Spacer(minLength: 8)
            if let title = model.undoTitle {
                Button(title) { model.undoTrash() }
                    .keyboardShortcut("z")
            }
            Text("Files: \(model.tree.files)").monospacedDigit()
            Text("Folders: \(model.tree.folders)").monospacedDigit()
            switch model.state {
            case .scanning:
                ProgressView().controlSize(.small)
                Button("Stop") { model.stop() }
            case .done, .stopped:
                Button("Scan Again") { model.start() }
            }
        }
        .font(.callout)
    }

    private var breadcrumbs: some View {
        let path = model.currentFolder
        return HStack(spacing: 2) {
            ForEach(0...path.count, id: \.self) { depth in
                if depth > 0 { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
                let name = depth == 0 ? model.tree.root.name : path[depth - 1]
                if depth == path.count {
                    Text(verbatim: name).fontWeight(.semibold).lineLimit(1)
                } else {
                    Button { model.open(Array(path.prefix(depth))) } label: { Text(verbatim: name).lineLimit(1) }
                        .buttonStyle(.link)
                }
            }
        }
    }

    /// An item came back from the Trash into a folder the map no longer has.
    private var rescanNotice: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.clockwise.circle.fill").foregroundStyle(.orange).font(.title3)
            Text("Items were put back that the map cannot place. Scan again to include them.")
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

/// The largest items of the folder shown as a list, the same data as the map, for VoiceOver and
/// for reading exact sizes. A click selects, a double click goes into a folder.
struct SpaceMapTable: View {
    @ObservedObject var model: SpaceMapModel

    var body: some View {
        let rows = model.rows()
        List {
            ForEach(rows) { row in
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(row.isSmallerItems ? Color.gray : row.group.color).frame(width: 10, height: 10)
                    VStack(alignment: .leading, spacing: 0) {
                        if row.isSmallerItems { Text("Smaller items: \(row.items)").lineLimit(1) } else { Text(verbatim: row.name).lineLimit(1).truncationMode(.middle) }
                        Text(verbatim: ByteCountFormatter.string(fromByteCount: row.allocated, countStyle: .file) + "  ·  " + percent(row))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 1)
                .contentShape(Rectangle())
                .listRowBackground(model.selection == row.selection ? Color.accentColor.opacity(0.25) : Color.clear)
                .onTapGesture(count: 2) { open(row) }
                .onTapGesture { model.select(row.selection) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label(of: row))
                .accessibilityAddTraits(model.selection == row.selection ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { model.select(row.selection) }
                .accessibilityAction(named: Text("Open")) { open(row) }
            }
        }
        .listStyle(.plain)
        .accessibilityLabel(Text("Largest items in \(model.currentNode.name)"))
    }

    private func percent(_ row: SpaceMapModel.Row) -> String {
        row.share.formatted(.percent.precision(.fractionLength(row.share < 0.1 ? 1 : 0)))
    }

    private func open(_ row: SpaceMapModel.Row) {
        guard !row.isSmallerItems, row.isDirectory, case .item(let path) = row.selection else { return }
        model.open(path)
    }

    private func label(of row: SpaceMapModel.Row) -> Text {
        let size = ByteCountFormatter.string(fromByteCount: row.allocated, countStyle: .file)
        let share = percent(row)
        if row.isSmallerItems { return Text(verbatim: [String(localized: "Smaller items: \(row.items)"), size, share].joined(separator: ", ")) }
        let kind: String
        switch (row.isDirectory, row.group) {
        case (true, _): kind = String(localized: "Folder")
        case (_, .media): kind = String(localized: "Media")
        case (_, .documents): kind = String(localized: "Documents")
        case (_, .apps): kind = String(localized: "Apps")
        case (_, .archives): kind = String(localized: "Archives")
        case (_, .other): kind = String(localized: "Other")
        }
        return Text(verbatim: [row.name, kind, size, share].joined(separator: ", "))
    }
}

/// The space map: one Canvas with a rectangle per file or folder, area = what it takes on disk,
/// colour = kind of file, name and size written where they fit. A click selects, a double click
/// goes into a folder.
struct SpaceMapView: View {
    @ObservedObject var model: SpaceMapModel

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                let tiles = model.tiles(in: geo.size)
                let selected = selectedTile(in: tiles)
                Canvas { context, _ in
                    for tile in tiles { draw(tile, selected: tile == selected, in: &context) }
                }
                .contentShape(Rectangle())
                .overlay(MapContextMenu { point in
                    guard let tile = tile(at: point, in: tiles), !tile.isSmallerItems else { return nil }
                    model.select(.item(model.fullPath(of: tile)))
                    return FileActions.nsMenu(menu(for: model.fullPath(of: tile)))
                })
                .gesture(SpatialTapGesture(count: 2).onEnded { enter(tileAt: $0.location, in: tiles) })
                .simultaneousGesture(SpatialTapGesture().onEnded { select(tileAt: $0.location, in: tiles) })
            }
            .accessibilityLabel(Text("Space map of \(model.tree.root.name)"))
            legend
        }
    }

    private var legend: some View {
        HStack(spacing: 12) {
            ForEach(SpaceGroup.allCases, id: \.self) { group in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2).fill(group.color).frame(width: 10, height: 10)
                    Text(group.title).font(.caption)
                }
            }
            Spacer()
        }
    }

    /// The commands for one item of the map.
    private func menu(for path: [String]) -> [FileAction] {
        let url = model.url(of: path)
        var list = [FileAction(title: String(localized: "Reveal in Bamboo", comment: "Space map context menu: show the item in the file browser window"), symbol: "arrow.turn.down.right") {
            SpaceMapReveal.reveal(url)
        }]
        list.append(FileAction(title: String(localized: "Show in Finder"), symbol: "folder") { NSWorkspace.shared.activateFileViewerSelecting([url]) })
        if !path.isEmpty {
            list.append(.separator)
            list.append(FileAction(title: String(localized: "Move to Trash"), symbol: "trash") { model.moveToTrash(path) })
        }
        return list
    }

    private func tile(at point: CGPoint, in tiles: [TreemapTile]) -> TreemapTile? {
        tiles.first { $0.rect.contains(point) }
    }

    private func selectedTile(in tiles: [TreemapTile]) -> TreemapTile? {
        switch model.selection {
        case .item(let path)?: return tiles.first { !$0.isSmallerItems && model.fullPath(of: $0) == path }
        case .smaller(let path)?: return path == model.currentFolder ? tiles.first(where: \.isSmallerItems) : nil
        case nil: return nil
        }
    }

    private func select(tileAt point: CGPoint, in tiles: [TreemapTile]) {
        // The second click of a double click selects too, after the folder was entered.
        if let event = NSApp.currentEvent, event.clickCount >= 2 { return }
        guard let tile = tile(at: point, in: tiles) else { model.select(nil); return }
        model.select(tile.isSmallerItems ? .smaller(model.currentFolder) : .item(model.fullPath(of: tile)))
    }

    /// A folder opens; a file takes you into the folder it lies in (when that is a new one).
    private func enter(tileAt point: CGPoint, in tiles: [TreemapTile]) {
        guard let tile = tile(at: point, in: tiles), !tile.isSmallerItems else { return }
        let full = model.fullPath(of: tile)
        let target = tile.isDirectory ? full : Array(full.dropLast())
        if target != model.currentFolder { model.open(target) } else { model.select(nil) }
    }

    private func draw(_ tile: TreemapTile, selected: Bool, in context: inout GraphicsContext) {
        let r = tile.rect.insetBy(dx: 0.5, dy: 0.5)
        guard r.width > 0, r.height > 0 else { return }
        let fill = tile.isSmallerItems ? Color.gray.opacity(0.35) : tile.group.color.opacity(0.75)
        context.fill(Path(r), with: .color(fill))
        if selected { context.stroke(Path(r.insetBy(dx: 1, dy: 1)), with: .color(.primary), lineWidth: 2) }
        // Two lines of caption text need about 32 pt; less is clipped to a stub that cannot be read.
        guard r.width >= 64, r.height >= 34 else { return }
        let name = tile.isSmallerItems ? String(localized: "Smaller items: \(tile.items)") : tile.name
        let size = ByteCountFormatter.string(fromByteCount: tile.allocated, countStyle: .file)
        let text = Text("\(name)\n\(size)").font(.caption).foregroundColor(.white)
        var clipped = context
        clipped.clip(to: Path(r.insetBy(dx: 3, dy: 2)))
        clipped.draw(clipped.resolve(text), at: CGPoint(x: r.minX + 4, y: r.minY + 3), anchor: .topLeading)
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
            return MainActor.assumeIsolated { menuAt(point) }
        }
    }
}
