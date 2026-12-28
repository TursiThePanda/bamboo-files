import AppKit
import Combine
import SwiftUI

/// The Columns view, as Finder's: one column for every folder on the way, the content of the selected
/// folder in the next one, and for a selected file its preview.
///
/// The tab's folder is the column with the selection, so everything that acts on the tab (the menus, ⌘⌫,
/// F5, Paste) means what is selected. A click in another column makes that one the tab's folder.
struct ColumnsView: View {
    @ObservedObject var tab: TabModel
    let window: WindowModel
    let pane: PaneModel
    @StateObject private var model = ColumnsModel()
    @ObservedObject private var settings = Settings.shared
    @AppStorage("showPreview") private var showPreview = false
    @State private var widthAtDrag: CGFloat?

    var body: some View {
        let folders = ColumnsModel.folders(of: tab)
        // With the panel open the preview is there already.
        let preview = showPreview ? nil : ColumnsModel.previewItem(of: tab)
        GeometryReader { geo in
            let grid = ColumnGrid(pane: geo.size.width - Self.endWidth, wanted: settings.browserColumnWidth,
                                  columns: folders.count, preview: preview != nil, dragging: widthAtDrag != nil)
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        ForEach(Array(folders.enumerated()), id: \.element) { index, folder in
                            column(folder, next: index + 1 < folders.count ? folders[index + 1] : nil)
                                .frame(width: grid.width(at: index))
                            if index < grid.shown - 1 { divider(grid) }
                        }
                        if let preview {
                            ColumnPreview(item: preview)
                                .frame(width: grid.previewWidth)
                                .id(preview.url)
                            if grid.used < grid.shown { divider(grid) }
                        }
                        // Empty columns up to the edge of the pane.
                        ForEach(grid.used..<max(grid.used, grid.shown), id: \.self) { index in
                            Color.clear.frame(width: grid.width(at: index))
                            if index < grid.shown - 1 { divider(grid) }
                        }
                        Color.clear.frame(width: Self.endWidth).id("end")
                    }
                    .frame(maxHeight: .infinity)
                }
                .onAppear {
                    model.start(tab)
                    model.show(folders)
                    toEnd(proxy)
                }
                .onDisappear { model.stop() }
                .onChange(of: folders) { _, now in model.show(now); toEnd(proxy) }
                .onChange(of: preview?.url) { _, now in if now != nil { toEnd(proxy) } }
                // The pane got narrower (Get Info, the window): the last column stays in sight.
                .onChange(of: grid.fits) { _, fits in if !fits, widthAtDrag == nil { toEnd(proxy) } }
            }
        }
    }

    private static let endWidth: CGFloat = 1

    /// The last column in sight, once it is laid out.
    private func toEnd(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.async { proxy.scrollTo("end", anchor: .trailing) }
    }

    @ViewBuilder private func column(_ folder: URL, next: URL?) -> some View {
        let isActive = folder == tab.url.asColumn
        let listing = model.listings[folder]
        ZStack {
            ColumnTable(folder: folder, listing: listing ?? .init(), isActive: isActive,
                        marked: isActive ? nil : next, selection: isActive ? tab.selection : [],
                        rowHeight: DetailsView.rowHeight(settings.listIconSize),
                        tab: tab, window: window, pane: pane, model: model)
            if let error = isActive ? tab.error : model.errors[folder] {
                VStack(spacing: 8) {
                    Image(systemName: "lock").font(.title2)
                    Text(error).font(.callout).multilineTextAlignment(.center)
                    if isActive, tab.refusedByMacOS || TrashStore.shared.contains(folder) {
                        Button("Open Full Disk Access Settings") { TrashStore.openFullDiskAccessSettings() }.controlSize(.small)
                    }
                }
                .foregroundStyle(.secondary)
                .padding(12)
            } else if listing == nil {
                ProgressView().controlSize(.small)
            } else if listing?.items.isEmpty == true {
                Text("Empty folder").foregroundStyle(.secondary).allowsHitTesting(false)
            }
        }
    }

    /// Drag to change the width of the columns.
    private func divider(_ grid: ColumnGrid) -> some View {
        Divider()
            .overlay {
                Color.clear.frame(width: 9).contentShape(Rectangle())
                    .pointerStyle(.columnResize)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { drag in
                            let from = widthAtDrag ?? grid.slot - 1
                            widthAtDrag = from
                            settings.browserColumnWidth = (from + drag.translation.width).rounded().clamped(to: Settings.browserColumnRange)
                        }
                        .onEnded { _ in widthAtDrag = nil })
            }
            .zIndex(1)
    }
}

/// The widths in the Columns view. All columns are equally wide, and as many as come nearest to the width
/// that was set fill the pane exactly: no narrow strip is left at its edge, and every column has its own edge
/// (David, 2026-12-28). The width depends on the pane alone, so nothing moves when a column is added.
struct ColumnGrid {
    /// A column with the 1 pt line after it.
    let slot: CGFloat
    /// Places taken by the folders and the preview.
    let used: Int
    /// Places drawn: those, and empty ones up to the edge of the pane.
    let shown: Int
    /// Everything is in sight; otherwise the view scrolls.
    var fits: Bool { used <= places }
    let previewWidth: CGFloat
    private let places: Int
    /// What whole points leave over, for the last place.
    private let rest: CGFloat

    /// `dragging`: the width follows the pointer exactly, and is fitted to the pane afterwards.
    init(pane: CGFloat, wanted: CGFloat, columns: Int, preview: Bool, dragging: Bool) {
        let pane = max(pane, 1), least = Settings.browserColumnRange.lowerBound + 1
        let most = max(1, Int(pane / least))
        let places = dragging ? max(1, Int(pane / (wanted + 1))) : min(most, max(1, Int((pane / (wanted + 1)).rounded())))
        let slot = dragging ? wanted + 1 : max(1, (pane / CGFloat(places)).rounded(.down))
        // A picture needs some room: as many places as make 260 pt.
        let span = preview ? max(1, Int((260 / slot).rounded(.up))) : 0
        self.places = places
        self.slot = slot
        used = columns + span
        shown = max(places, used)
        rest = used <= places ? max(0, pane - CGFloat(places) * slot) : 0
        previewWidth = slot * CGFloat(span) - (used < shown ? 1 : 0) + (used < shown ? 0 : rest)
    }

    /// The last place has no line after it, the edge of the pane is there.
    func width(at index: Int) -> CGFloat { index == shown - 1 ? slot + rest : slot - 1 }
}

/// The selected file in the last column.
private struct ColumnPreview: View {
    let item: FileItem

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                ItemPicture(item: item).frame(maxWidth: .infinity).frame(height: 240)
                Text(item.displayName).font(.headline).multilineTextAlignment(.center).textSelection(.enabled)
                Text(verbatim: [item.kind, item.size.map { Format.size.string(fromByteCount: $0) } ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 4) {
                    date("Date Modified", item.modified)
                    date("Date Created", item.created)
                }
                .font(.callout)
                Button(InspectorAccess.title) { InspectorAccess.toggle() }.controlSize(.small)
            }
            .padding(12)
        }
    }

    @ViewBuilder private func date(_ title: LocalizedStringKey, _ date: Date?) -> some View {
        if let date {
            GridRow {
                Text(title).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                Text(verbatim: Format.date.string(from: date))
            }
        }
    }
}

/// What the columns show: the listing of every folder on the way and of the selected one.
@MainActor
final class ColumnsModel: ObservableObject {
    struct Listing {
        var items: [FileItem] = []
        /// Another number for every change, so a table need not compare thousands of items.
        var version = 0
    }
    @Published private(set) var listings: [URL: Listing] = [:]
    @Published private(set) var errors: [URL: String] = [:]
    private weak var tab: TabModel?
    /// The tab's own folder, which the tab lists and watches itself.
    private var home: URL? { tab?.url.asColumn }
    private var folders: [URL] = []
    private var loads: [URL: Task<Void, Never>] = [:]
    private var watchers: [URL: DirectoryWatcher] = [:]
    private var bag: [AnyCancellable] = []
    private var version = 0

    /// The folders on the way to the tab's folder, that folder, and the one selected in it.
    static func folders(of tab: TabModel) -> [URL] {
        var list = PathBar.places(to: tab.url).map(\.asColumn)
        if list.last != tab.url.asColumn { list.append(tab.url.asColumn) }
        let chosen = tab.selection.count == 1 ? tab.selectedItems : []
        if let folder = chosen.first, folder.isBrowsable { list.append(folder.url.asColumn) }
        // A link can lead back to a folder on the way: every column has its own place.
        var seen = Set<URL>()
        return list.filter { seen.insert($0).inserted }
    }

    static func previewItem(of tab: TabModel) -> FileItem? {
        guard tab.selection.count == 1, let item = tab.selectedItems.first, !item.isBrowsable else { return nil }
        return item
    }

    func start(_ tab: TabModel) {
        guard self.tab !== tab else { return }
        self.tab = tab
        bag = []
        tab.$items.sink { [weak self, weak tab] items in
            MainActor.assumeIsolated {
                // While it loads the tab has nothing to show; the column keeps what it has.
                guard let self, let tab, !tab.isLoading || !items.isEmpty else { return }
                self.set(items, for: tab.url.asColumn)
            }
        }.store(in: &bag)
        tab.$sortOrder.dropFirst().removeDuplicates().sink { [weak self] order in
            MainActor.assumeIsolated {
                guard let self else { return }
                for (folder, listing) in self.listings where folder != self.home { self.sort(folder, listing, by: order) }
            }
        }.store(in: &bag)
        Settings.shared.$showHidden.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.reloadOthers() }.store(in: &bag)
        FileIconsRefresh.shared.$generation.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.reloadOthers() }.store(in: &bag)
        NotificationCenter.default.publisher(for: .remoteFolderChanged).compactMap { $0.object as? URL }.sink { [weak self] folder in
            MainActor.assumeIsolated {
                guard let self else { return }
                let changed = folder.asColumn
                if changed != self.home, self.folders.contains(changed) { self.load(changed) }
            }
        }.store(in: &bag)
        NotificationCenter.default.publisher(for: .tagsChanged).receive(on: DispatchQueue.main).sink { [weak self] _ in self?.reloadOthers() }.store(in: &bag)
    }

    func stop() {
        for task in loads.values { task.cancel() }
        loads = [:]
        watchers = [:]
        bag = []
        tab = nil
    }

    /// The columns on screen now. A folder that has none any more is forgotten, so it is read afresh.
    func show(_ now: [URL]) {
        folders = now
        let kept = Set(now)
        for (folder, task) in loads where !kept.contains(folder) { task.cancel(); loads[folder] = nil }
        watchers = watchers.filter { kept.contains($0.key) }
        if listings.keys.contains(where: { !kept.contains($0) }) { listings = listings.filter { kept.contains($0.key) } }
        if errors.keys.contains(where: { !kept.contains($0) }) { errors = errors.filter { kept.contains($0.key) } }
        for folder in now where folder != home {
            // The tab watches its own folder.
            if watchers[folder] == nil || watchers[folder]?.isDead == true, folder.isFileURL {
                watchers[folder] = DirectoryWatcher(url: folder) { [weak self] in self?.load(folder) }
            }
            if listings[folder] == nil, loads[folder] == nil, errors[folder] == nil { load(folder, wait: true) }
        }
    }

    private func reloadOthers() { for folder in folders where folder != home { load(folder) } }

    private func set(_ items: [FileItem], for folder: URL) {
        version += 1
        listings[folder] = Listing(items: items, version: version)
        errors[folder] = nil
    }

    /// `wait`: a moment first. With an arrow key held down every folder on the way would be asked for.
    private func load(_ folder: URL, wait: Bool = false) {
        guard let tab else { return }
        loads[folder]?.cancel()
        let order = tab.sortOrder, showHidden = Settings.shared.showHidden
        loads[folder] = Task { [weak self] in
            if wait {
                try? await Task.sleep(for: .milliseconds(folder.isRemote ? 250 : 60))
                if Task.isCancelled { return }
            }
            let result = try? await VolumeGate.shared.run(on: folder, .listing, stoppable: { cancelled in
                FolderListing.read(folder, showHidden: showHidden, order: order, cancelled: cancelled)
            })
            guard !Task.isCancelled, let self, let result else { return }
            self.loads[folder] = nil
            // It became the tab's own folder meanwhile, which has its own listing.
            if folder == self.home, self.listings[folder] != nil { return }
            switch result {
            case .success(let items): self.set(self.tab?.sortOrder == order ? items : self.tab?.sortOrder.sort(items) ?? items, for: folder)
            case .failure(let error):
                self.listings[folder] = Listing()
                self.errors[folder] = error.localizedDescription
            }
        }
    }

    /// Short lists at once, long ones off the main thread, as the tab does with its own.
    private func sort(_ folder: URL, _ listing: Listing, by order: SortOrder) {
        guard listing.items.count > 4000 else { set(order.sort(listing.items), for: folder); return }
        let list = listing.items, version = listing.version
        Task { [weak self] in
            guard let sorted = try? await offMain({ order.sort(list) }), let self, self.tab?.sortOrder == order,
                  let now = self.listings[folder] else { return }
            // Listed again meanwhile.
            guard now.version == version else { self.sort(folder, now, by: order); return }
            self.set(sorted, for: folder)
        }
    }

    /// Makes a column the tab's folder, with what it shows at once.
    func activate(_ folder: URL) {
        guard let tab, folder != tab.url.asColumn else { return }
        tab.go(to: folder, listing: listings[folder]?.items)
    }
}

/// One column: a table with only names.
private struct ColumnTable: NSViewRepresentable {
    let folder: URL
    let listing: ColumnsModel.Listing
    let isActive: Bool
    /// The folder of the next column, which is marked in this one.
    let marked: URL?
    let selection: Set<URL>
    let rowHeight: CGFloat
    let tab: TabModel
    let window: WindowModel
    let pane: PaneModel
    let model: ColumnsModel

    func makeCoordinator() -> Coordinator { Coordinator(folder: folder, tab: tab, window: window, pane: pane, model: model) }

    static func dismantleNSView(_ view: NSScrollView, coordinator: Coordinator) { coordinator.stop() }

    func makeNSView(context: Context) -> NSScrollView {
        let table = BambooTableView()
        table.coordinator = context.coordinator
        table.style = .plain
        table.headerView = nil
        table.backgroundColor = .clear
        table.allowsMultipleSelection = true
        table.allowsTypeSelect = true
        table.rowHeight = rowHeight
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        let column = NSTableColumn(identifier: .fileName)
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.target = context.coordinator
        table.action = #selector(Coordinator.clicked)
        table.doubleAction = #selector(Coordinator.doubleClicked)
        let promised = NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
        table.registerForDraggedTypes([NSPasteboard.PasteboardType.fileURL, .URL, RemoteDragItem.addressType] + promised)
        table.setDraggingSourceOperationMask([.copy, .move, .link], forLocal: false)
        table.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.setAccessibilityLabel(folder.displayName)
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        context.coordinator.table = table
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.update(listing, isActive: isActive, marked: marked, selection: selection, rowHeight: rowHeight)
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, FileTableOwner {
        weak var table: BambooTableView?
        let folder: URL
        var tab: TabModel!
        var window: WindowModel!
        private let pane: PaneModel
        private let model: ColumnsModel
        private var items: [FileItem] = []
        private var version = -1
        private var isActive = false
        private var syncing = false
        private var renaming: URL?
        private var waiting: (() -> Void)?
        private var bag: [AnyCancellable] = []
        private let springLoader = SpringLoader()
        private var dropTarget: URL?

        init(folder: URL, tab: TabModel, window: WindowModel, pane: PaneModel, model: ColumnsModel) {
            self.folder = folder
            self.tab = tab
            self.window = window
            self.pane = pane
            self.model = model
            super.init()
            tab.$renameRequest.receive(on: DispatchQueue.main).sink { [weak self] url in
                if url != nil { self?.startRename() }
            }.store(in: &bag)
            window.$activePaneIndex.removeDuplicates().dropFirst().receive(on: DispatchQueue.main).sink { [weak self] index in
                guard let self, self.isActive, window.dualPane, window.panes.indices.contains(index), window.panes[index] === pane else { return }
                self.takeKeys()
            }.store(in: &bag)
            // The items are the same then, so `update` would leave the rows as they are.
            IconTint.shared.$color.combineLatest(IconTint.shared.$folderColor).dropFirst().map { _ in }
                .merge(with: TagStore.shared.$tags.dropFirst().map { _ in }, FileIconsRefresh.shared.$generation.dropFirst().map { _ in })
                .receive(on: DispatchQueue.main).sink { [weak self] in
                    guard let self, let table = self.table else { return }
                    if self.renaming != nil { self.redrawAfterRename = true } else { self.redraw(table) }
                }.store(in: &bag)
        }

        private var redrawAfterRename = false
        private func redraw(_ table: NSTableView) {
            redrawAfterRename = false
            table.enumerateAvailableRowViews { row, _ in row.needsDisplay = true }
            table.reloadData(forRowIndexes: IndexSet(integersIn: 0..<table.numberOfRows), columnIndexes: [0])
        }

        func stop() {
            bag = []
            springLoader.cancel()
            guard let table else { return }
            table.enumerateAvailableRowViews { row, _ in (row.view(atColumn: 0) as? ColumnCell)?.stop() }
        }

        private func item(atRow row: Int) -> FileItem? { items.indices.contains(row) ? items[row] : nil }

        func update(_ listing: ColumnsModel.Listing, isActive: Bool, marked: URL?, selection: Set<URL>, rowHeight: CGFloat) {
            guard let table else { return }
            // Reloading the table would end the typing of a name; it catches up afterwards.
            if renaming != nil {
                waiting = { [weak self] in self?.update(listing, isActive: isActive, marked: marked, selection: selection, rowHeight: rowHeight) }
                return
            }
            let becameActive = isActive && !self.isActive
            self.isActive = isActive
            syncing = true
            defer { syncing = false }
            var isNew = false
            if listing.version != version || table.rowHeight != rowHeight {
                isNew = version <= 0
                let old = items
                items = listing.items
                version = listing.version
                if table.rowHeight == rowHeight, old.count == items.count, table.numberOfRows == items.count,
                   zip(old, items).allSatisfy({ $0.url == $1.url }) {
                    table.reloadData(forRowIndexes: IndexSet(items.indices.filter { items[$0] != old[$0] }), columnIndexes: [0])
                } else {
                    table.rowHeight = rowHeight
                    table.reloadData()
                }
            }
            let rows: IndexSet
            if isActive {
                rows = IndexSet(items.indices.filter { selection.contains(items[$0].url) })
            } else if let marked {
                let name = marked.lastPathComponent
                rows = IndexSet(items.indices.filter { items[$0].name == name && items[$0].url.asColumn == marked })
            } else { rows = [] }
            if rows != table.selectedRowIndexes {
                table.selectRowIndexes(rows, byExtendingSelection: false)
                if let first = rows.first { table.scrollRowToVisible(first) }
            } else if isNew, let first = rows.first { table.scrollRowToVisible(first) }
            if becameActive {
                tab.visibleItems = { [weak self] in
                    guard let self, let table = self.table else { return [] }
                    let rows = table.rows(in: table.visibleRect)
                    return (rows.location..<rows.location + rows.length).compactMap { self.item(atRow: $0)?.url }
                }
                // Not while SwiftUI updates its views.
                DispatchQueue.main.async { [weak self] in if self?.isActive == true { self?.takeKeys() } }
            }
            if isActive, tab.renameRequest != nil { DispatchQueue.main.async { [weak self] in self?.startRename() } }
        }

        /// The arrow keys follow the active column, unless a name, path or search is being typed.
        private func takeKeys() {
            guard let table, let host = table.window, window.activePane === pane, host.firstResponder !== table,
                  !(host.firstResponder is NSText), !tab.isEditingPath, tab.searchText == nil else { return }
            host.makeFirstResponder(table)
        }

        // MARK: FileTableOwner

        /// What the keys and the Edit menu act on: what is selected in the tab. A column that only has the focus
        /// (⇧Tab) marks the folder that is open beside it, and ⌘⌫ there trashed that folder.
        var selectedURLs: [URL] { tab.url.asColumn == folder ? markedURLs : tab.selectedURLs }

        private var markedURLs: [URL] { table?.selectedRowIndexes.compactMap { item(atRow: $0)?.url } ?? [] }

        func focused() { window.focus(pane) }

        func menu(forRow row: Int) -> NSMenu {
            window.focus(pane)
            let clicked = item(atRow: row)
            if let table, clicked != nil, !table.selectedRowIndexes.contains(row) {
                table.selectRowIndexes([row], byExtendingSelection: false)
            }
            let chosen = Set(markedURLs)
            if tab.url.asColumn != folder {
                model.activate(folder)
                tab.selection = clicked == nil ? [] : chosen
            }
            return FileActions.nsMenu(FileActions.menu(for: clicked == nil ? [] : tab.selectedItems, tab: tab, window: window))
        }

        /// → into the selected folder, ← back to the column before.
        func step(right: Bool) -> Bool {
            if right {
                guard tab.selection.count == 1, let folder = tab.selectedItems.first, folder.isBrowsable else { return true }
                let target = folder.url.asColumn
                let listed = model.listings[target]?.items
                model.activate(target)
                if tab.url.asColumn == target, let first = listed?.first { tab.selection = [first.url] }
            } else {
                let way = ColumnsModel.folders(of: tab), here = tab.url.asColumn
                guard let index = way.firstIndex(of: here), index > 0 else { return true }
                let listed = model.listings[way[index - 1]]?.items
                model.activate(way[index - 1])
                if let left = listed?.first(where: { $0.name == here.lastPathComponent && $0.url.asColumn == here }) { tab.selection = [left.url] }
            }
            return true
        }

        // MARK: Table

        func numberOfRows(in tableView: NSTableView) -> Int { items.count }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            let view = tableView.makeView(withIdentifier: .columnRow, owner: self) as? ColumnRowView ?? ColumnRowView()
            view.identifier = .columnRow
            return view
        }

        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            guard let item = item(atRow: row) else { return nil }
            let cell = tableView.makeView(withIdentifier: .fileName, owner: self) as? ColumnCell ?? ColumnCell(delegate: self)
            cell.show(item, iconSize: Settings.shared.listIconSize)
            return cell
        }

        func tableView(_ tableView: NSTableView, didRemove rowView: NSTableRowView, forRow row: Int) {
            guard rowView.numberOfColumns > 0 else { return }
            (rowView.view(atColumn: 0) as? ColumnCell)?.stop()
        }

        func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? {
            item(atRow: row)?.displayName
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !syncing else { return }
            choose()
        }

        /// What is selected here is the tab's selection, and this column its folder.
        private func choose() {
            let chosen = Set(markedURLs)
            model.activate(folder)
            if tab.selection != chosen { tab.selection = chosen }
            QuickLook.shared.update(tab.selectedURLs)
        }

        /// A click on the row that is marked already changes no selection, but makes the column active.
        @objc func clicked() { if tab.url.asColumn != folder { choose() } }

        @objc func doubleClicked() {
            guard let table, let item = item(atRow: table.clickedRow) else { return }
            tab.open(item)
        }

        // MARK: Rename

        private func startRename() {
            guard isActive, let url = tab.renameRequest, let table else { return }
            if let open = renaming {
                tab.renameRequest = nil
                if open == url { return }
                table.window?.makeFirstResponder(table)
                guard renaming == nil else { return }
                tab.renameRequest = url
            }
            guard let row = items.firstIndex(where: { $0.url == url }) else { return }
            tab.renameRequest = nil
            table.selectRowIndexes([row], byExtendingSelection: false)
            table.scrollRowToVisible(row)
            guard let field = (table.view(atColumn: 0, row: row, makeIfNecessary: true) as? ColumnCell)?.textField else { return }
            renaming = url
            field.stringValue = url.lastPathComponent
            field.isEditable = true
            field.isSelectable = true
            table.window?.makeFirstResponder(field)
            guard let editor = field.currentEditor() else { endRename(field, url); return }
            let name = field.stringValue
            editor.selectedRange = NSRange(location: 0, length: ((items[row].isBrowsable ? name : NameExtension.stem(name)) as NSString).length)
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard let field = obj.object as? NSTextField, let url = renaming else { return }
            renaming = nil
            let item = items.first { $0.url == url }
            let typed = field.stringValue
            let renamed = (obj.userInfo?["NSTextMovement"] as? Int) == NSTextMovement.cancel.rawValue ? nil
                : FileQueue.rename(url, to: typed, isFolder: item?.isBrowsable ?? false, failed: { [weak self, weak field] in
                    guard let self, let item = self.items.first(where: { $0.url == url }) else { return }
                    field?.attributedStringValue = FileNameText.make(item)
                    self.tab.selection = [url]
                })
            endRename(field, renamed == nil ? url : nil)
            if let renamed { tab.selection = [renamed] }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.cancelOperation(_:)), let field = control as? NSTextField else { return false }
            let url = renaming
            renaming = nil
            field.abortEditing()
            endRename(field, url)
            return true
        }

        /// `unchanged`: the file that keeps its name, whose text comes back.
        private func endRename(_ field: NSTextField, _ unchanged: URL?) {
            renaming = nil
            field.isEditable = false
            field.isSelectable = false
            if let unchanged, let item = items.first(where: { $0.url == unchanged }) { field.attributedStringValue = FileNameText.make(item) }
            table?.window?.makeFirstResponder(table)
            if redrawAfterRename { DispatchQueue.main.async { [weak self] in if let self, self.renaming == nil, let table = self.table { self.redraw(table) } } }
            guard let later = waiting else { return }
            waiting = nil
            DispatchQueue.main.async { later() }
        }

        // MARK: Drag and drop

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            if let table = tableView as? BambooTableView, !table.pressOnItem { return nil }
            guard let item = item(atRow: row) else { return nil }
            return item.url.isFileURL ? item.url as NSURL : RemoteDragItem(item)
        }

        /// The press gave this column the keys, but no selection changed: ⌘⌫ would act on the column that was
        /// active before, while the dragged row stands out here.
        func tableView(_ tableView: NSTableView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            DispatchQueue.main.async { [weak self] in
                guard let self, let table = self.table, table.window?.firstResponder === table, self.tab.url.asColumn != self.folder else { return }
                self.choose()
            }
        }

        func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                       proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
            let inner = op == .on ? item(atRow: row).flatMap { $0.isBrowsable ? $0.url : nil } : nil
            if inner == nil { tableView.setDropRow(-1, dropOperation: .on) }
            let target = inner ?? folder
            let operation = DropRules.operation(info, into: target)
            dropTarget = operation.isEmpty ? nil : target
            springLoader.hover(operation.isEmpty ? nil : inner, stillOver: { [weak self, weak tableView] in
                guard let self, let tableView, let window = tableView.window else { return false }
                let point = window.convertPoint(fromScreen: NSEvent.mouseLocation)
                return self.item(atRow: tableView.row(at: tableView.convert(point, from: nil)))?.url == target
            }, open: { [weak self] url in
                guard let self else { return }
                // As a click does: from this column on it is a step down, which stays in Columns.
                self.model.activate(self.folder)
                self.tab.go(to: url)
            })
            return operation
        }

        func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                       dropOperation: NSTableView.DropOperation) -> Bool {
            springLoader.cancel()
            guard let target = dropTarget else { return false }
            dropTarget = nil
            return DropRules.perform(info, into: target)
        }
    }
}

/// A selected row in the highlight colour, as in Details, up to the edges of the narrow column.
private final class ColumnRowView: NSTableRowView {
    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        MainActor.assumeIsolated { IconTint.shared.color }.withAlphaComponent(isEmphasized ? 0.42 : 0.22).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 0.5), xRadius: 6, yRadius: 6).fill()
    }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
}

/// The icon, the name and, for a folder, the arrow to the next column.
private final class ColumnCell: NSTableCellView {
    private let picture = NSImageView()
    private let arrow = NSImageView(image: NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil) ?? NSImage())
    private var side: [NSLayoutConstraint] = []
    private var shown: URL?
    private var work: Task<Void, Never>?

    init(delegate: NSTextFieldDelegate) {
        super.init(frame: .zero)
        identifier = .fileName
        let text = NSTextField(labelWithString: "")
        text.lineBreakMode = .byTruncatingMiddle
        // A name cut short shows whole under the pointer.
        text.allowsExpansionToolTips = true
        text.delegate = delegate
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        arrow.symbolConfiguration = .init(pointSize: 9, weight: .semibold)
        arrow.contentTintColor = .tertiaryLabelColor
        for view in [picture, text, arrow] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        textField = text
        imageView = picture
        side = [picture.widthAnchor.constraint(equalToConstant: 16), picture.heightAnchor.constraint(equalToConstant: 16)]
        NSLayoutConstraint.activate(side + [
            picture.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            picture.centerYAnchor.constraint(equalTo: centerYAnchor),
            text.leadingAnchor.constraint(equalTo: picture.trailingAnchor, constant: 6),
            text.centerYAnchor.constraint(equalTo: centerYAnchor),
            text.trailingAnchor.constraint(equalTo: arrow.leadingAnchor, constant: -4),
            arrow.widthAnchor.constraint(equalToConstant: 10),
            arrow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            arrow.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { nil }

    func stop() {
        work?.cancel()
        work = nil
    }

    func show(_ item: FileItem, iconSize: CGFloat) {
        stop()
        shown = item.url
        for constraint in side { constraint.constant = iconSize }
        arrow.isHidden = !item.isBrowsable
        textField?.attributedStringValue = FileNameText.make(item)
        textField?.setAccessibilityLabel(item.tags.isEmpty ? item.displayName
            : String(localized: "\(item.displayName), tags: \(item.tags.joined(separator: ", "))", comment: "VoiceOver: a file name, then its tag names"))
        // What is in memory at once, the file's own icon or picture later, as in Details (BAM-148).
        picture.image = item.shownIcon
        guard item.url.isFileURL || item.url.isMTP else { return }
        work = Task { [weak self] in
            var gotPicture = false
            if iconSize >= 32, !item.isDirectory,
               let image = await Thumbnails.image(for: item.url, size: iconSize, modified: item.modified, byteSize: item.size) {
                guard let self, !Task.isCancelled, self.shown == item.url else { return }
                self.picture.image = image
                gotPicture = true
            }
            guard item.url.isFileURL, FileIcons.asksForRealIcon(isDirectory: item.isDirectory, gotPicture: gotPicture),
                  let icon = await FileIcons.real(path: item.url.path, modified: item.modified),
                  let self, !Task.isCancelled, self.shown == item.url else { return }
            self.picture.image = item.themedIcon(icon)
        }
    }
}

private extension URL {
    /// The address of a folder written one way, always with "/" at the end: the path bar, the sidebar and
    /// a listing write it differently, and the columns are told apart by it.
    var asColumn: URL { isFileURL ? URL(fileURLWithPath: plainPath, isDirectory: true) : normalized }
}

private extension NSUserInterfaceItemIdentifier {
    static let fileName = NSUserInterfaceItemIdentifier("name")
    static let columnRow = NSUserInterfaceItemIdentifier("columnRow")
}
