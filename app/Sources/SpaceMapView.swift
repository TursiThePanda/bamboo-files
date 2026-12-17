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
        state = .scanning
        version += 1
        tree = DiskTree(root: DiskNode(name: SpaceMapModel.title(of: root), allocated: 0, isDirectory: true))
        folder = []
        selection = nil
        let url = root
        task = Task { [weak self] in
            for await snapshot in DiskTree.scan(url) {
                guard let self, !Task.isCancelled else { return }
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

    init(root: URL) { _model = StateObject(wrappedValue: SpaceMapModel(root: root)) }

    var body: some View {
        VStack(spacing: 8) {
            toolbar
            if !model.tree.unreadable.isEmpty { accessNotice }
            SpaceMapView(model: model)
            Text(verbatim: model.selectionText)
                .font(.callout).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(12)
        .frame(minWidth: 520, minHeight: 360)
        .navigationTitle(Text("Space map of \(model.tree.root.name)"))
        .onAppear { model.startOnce() }
        .onDisappear { model.stop() }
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

    /// Folders the scan could not open. Without Full Disk Access the way out is the system's
    /// setting; the app cannot turn it on itself, and the folders count only after a new scan.
    private var accessNotice: some View {
        let missing = model.tree.unreadable.count
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock.fill").foregroundStyle(.orange).font(.title3)
            VStack(alignment: .leading, spacing: 4) {
                if hasFullDiskAccess {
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
        }
        .padding(10)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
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
        guard let tile = tile(at: point, in: tiles) else { model.select(nil); return }
        model.select(tile.isSmallerItems ? .smaller(model.currentFolder) : .item(model.fullPath(of: tile)))
    }

    /// A folder opens; a file takes you into the folder it lies in (when that is a new one).
    private func enter(tileAt point: CGPoint, in tiles: [TreemapTile]) {
        guard let tile = tile(at: point, in: tiles), !tile.isSmallerItems else { return }
        let full = model.fullPath(of: tile)
        let target = tile.isDirectory ? full : Array(full.dropLast())
        if target != model.currentFolder { model.open(target) }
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
