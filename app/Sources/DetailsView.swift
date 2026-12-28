import AppKit
import Combine
import Quartz
import SwiftUI

/// The details view: an AppKit table, because it stays fast with tens of thousands of rows.
struct DetailsView: NSViewRepresentable {
    static func rowHeight(_ iconSize: CGFloat) -> CGFloat { max(22, iconSize + 6) }
    /// Starting width of each column, and the width a squeezed column grows back to when the
    /// user never set one.
    static let defaultWidths: [String: CGFloat] = [
        "name": 320, "modified": 170, "created": 170, "added": 170, "lastOpened": 170,
        "size": 90, "kind": 150, "permissions": 100, "owner": 90, "group": 90,
    ]

    @ObservedObject var tab: TabModel
    let window: WindowModel
    let pane: PaneModel

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// A closed tab or window: the pictures its rows still wait for are not fetched for nobody.
    static func dismantleNSView(_ view: NSScrollView, coordinator: Coordinator) {
        coordinator.cancelThumbnails()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let table = BambooTableView()
        table.coordinator = context.coordinator
        table.style = .inset
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.allowsColumnReordering = true
        table.allowsTypeSelect = true
        table.rowHeight = DetailsView.rowHeight(Settings.shared.listIconSize)
        // Bamboo sizes the columns itself (fitName): they always fit the pane. No sideways
        // scrolling, since a two-finger swipe sideways is Back and Forward.
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.doubleClicked)
        // File promises too: a Mail attachment, a Photos picture or a Safari image.
        let promised = NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
        table.registerForDraggedTypes([NSPasteboard.PasteboardType.fileURL, .URL, RemoteDragItem.addressType] + promised)
        table.setDraggingSourceOperationMask([.copy, .move, .link], forLocal: false)
        table.setDraggingSourceOperationMask([.copy, .move], forLocal: true)

        // Headers carry the sort key's (localized) title.
        let columns: [(String, SortKey)] = [
            ("name", .name), ("modified", .modified), ("created", .created), ("added", .added),
            ("lastOpened", .lastOpened), ("size", .size), ("kind", .kind),
            ("permissions", .permissions), ("owner", .owner), ("group", .group),
        ]
        for (id, key) in columns {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = key.title
            column.width = DetailsView.defaultWidths[id] ?? 100
            // rwxr-xr-x must fit whole: a cut "drw…---" says nothing.
            // Name keeps room for about twenty letters: at 110 pt the other columns kept their
            // full widths while every name was cut in the middle (Recents, with its extra column).
            column.minWidth = id == "permissions" ? 96 : id == "name" ? 150 : 44
            if id == "permissions" { column.width = max(column.width, 96) }
            column.sortDescriptorPrototype = NSSortDescriptor(key: key.rawValue, ascending: true)
            if id == "size" { column.headerCell.alignment = .right }
            column.resizingMask = .userResizingMask
            table.addTableColumn(column)
        }
        let headerMenu = NSMenu()
        headerMenu.delegate = context.coordinator
        table.headerView?.menu = headerMenu
        // Widths and order are saved by the table, one record per pane side (set in attach);
        // which columns show is Settings.columns / columnsRight.

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.contentView.postsFrameChangedNotifications = true
        scroll.drawsBackground = false
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        context.coordinator.attach(table: table, tab: tab, window: window, pane: pane)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.attach(table: scroll.documentView as! BambooTableView, tab: tab, window: window, pane: pane)
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSMenuDelegate, FileTableOwner {
        weak var table: BambooTableView?
        var tab: TabModel!
        var window: WindowModel!
        var pane: PaneModel!
        private var items: [FileItem] = []
        /// Which row holds which item: with Group By on there are heading rows between them. No place
        /// here takes a row number as an index into `items`.
        private var rows = GroupedRows()
        private func item(atRow row: Int) -> FileItem? { rows.item(at: row).map { items[$0] } }
        private var bag: [AnyCancellable] = []
        private var syncingSelection = false
        private var renaming: URL?
        /// The folder the rename began in, and whether the list changed since: it is shown when the
        /// typing ends, because reloading the table ends it and takes a half-typed name for the new one (#31).
        private var renamingIn: URL?
        private var changedWhileRenaming = false

        /// 0: the left (or only) pane, 1: the right pane.
        private var side: Int { window.panes.firstIndex { $0 === pane } == 1 ? 1 : 0 }

        func attach(table: BambooTableView, tab: TabModel, window: WindowModel, pane: PaneModel) {
            self.window = window
            self.pane = pane
            guard self.tab !== tab else { return }
            self.table = table
            self.tab = tab
            // Setting the name reads the saved widths and sort, which calls back into this
            // coordinator: only once `tab` is set.
            let autosave = side == 1 ? "BambooDetailsRight" : "BambooDetails"
            if table.autosaveName != autosave {
                restoring = true
                table.autosaveTableColumns = true
                table.autosaveName = autosave
                restoring = false
            }
            bag = []
            // The main queue, not the run loop: that one delivers in the default mode only, so a folder
            // that sprang open under a drag kept the parent's rows until the drop (#159). All three the
            // same way, so they arrive in the order they were sent.
            tab.$items.receive(on: DispatchQueue.main).sink { [weak self] list in self?.reload(list) }.store(in: &bag)
            tab.$selection.receive(on: DispatchQueue.main).sink { [weak self] sel in self?.applySelection(sel) }.store(in: &bag)
            tab.$renameRequest.receive(on: DispatchQueue.main).sink { [weak self] url in
                if url != nil { self?.startRenameWhenReady() }
            }.store(in: &bag)
            tab.$sortOrder.receive(on: RunLoop.main).sink { [weak self] order in self?.showSort(order) }.store(in: &bag)
            Settings.shared.$columns.merge(with: Settings.shared.$columnsRight)
                .receive(on: RunLoop.main).sink { [weak self] _ in self?.showColumns() }.store(in: &bag)
            IconTint.shared.$color.combineLatest(IconTint.shared.$folderColor).dropFirst()
                .receive(on: RunLoop.main).sink { [weak self] _ in
                    guard let self, let table = self.table else { return }
                    if self.renaming != nil { self.changedWhileRenaming = true; return }
                    table.enumerateAvailableRowViews { row, _ in row.needsDisplay = true }
                    // Folder icons are drawn in the colour too (FolderIcon).
                    table.reloadData(forRowIndexes: IndexSet(integersIn: 0..<table.numberOfRows),
                                     columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
                }.store(in: &bag)
            // A tag learned from a file (BAM-147) or edited in the sidebar: the dots follow, but
            // never under a name being edited.
            TagStore.shared.$tags.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
                guard let self, self.renaming == nil, let table = self.table else { return }
                let column = table.column(withIdentifier: NSUserInterfaceItemIdentifier("name"))
                guard column >= 0 else { return }
                table.reloadData(forRowIndexes: IndexSet(integersIn: 0..<table.numberOfRows), columnIndexes: IndexSet(integer: column))
            }.store(in: &bag)
            // A manual reload forgot the real icons (BAM-148): the visible rows ask again.
            FileIconsRefresh.shared.$generation.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.reloadVisibleIcons() }.store(in: &bag)
            Settings.shared.$relativeDates.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
                guard let self else { return }
                if self.renaming != nil { self.changedWhileRenaming = true } else { self.table?.reloadData() }
            }.store(in: &bag)
            Settings.shared.$listIconSize.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] size in self?.resizeIcons(size) }.store(in: &bag)
            tab.restorePlace(in: .details)
            tab.visibleItems = { [weak self] in
                guard let self, let table = self.table else { return [] }
                let rows = table.rows(in: table.visibleRect)
                return (rows.location..<rows.location + rows.length).compactMap { self.item(atRow: $0)?.url }
            }
            if let clip = table.enclosingScrollView?.contentView {
                clip.postsBoundsChangedNotifications = true
                NotificationCenter.default.publisher(for: NSView.boundsDidChangeNotification, object: clip)
                    .sink { [weak self, weak clip] _ in
                        MainActor.assumeIsolated {
                            // While a folder loads its list is empty and stands at the top: not a place to keep.
                            guard let self, let clip, clip.window != nil, !self.loadingRows, !self.items.isEmpty, self.tab.restoreTop == nil,
                                  !self.tab.items.isEmpty else { return }
                            self.tab.scrollTop = clip.bounds.origin.y
                            self.tab.scrollMode = .details
                        }
                    }.store(in: &bag)
                NotificationCenter.default.publisher(for: NSView.frameDidChangeNotification, object: clip)
                    .sink { [weak self] _ in self?.fitName() }.store(in: &bag)
            }
            // Switch Pane (Tab, ⌃`) and a click on the other pane's tabs or address only changed
            // which pane is active: the arrow keys stayed in the old pane while ⌘⌫, F5 and the
            // menus acted on the new one. The list follows the active pane.
            window.$activePaneIndex.removeDuplicates().dropFirst().receive(on: RunLoop.main)
                .sink { [weak self] index in self?.takeKeys(ifActive: index) }.store(in: &bag)
            DispatchQueue.main.async { [weak self] in self?.fitName(); self?.takeKeysWhenShown() }
        }

        /// The list that comes in place of another view takes the keys that went with it, else the
        /// arrows did nothing after a change of the view until a click.
        private func takeKeysWhenShown() {
            guard let table, let host = table.window, window.activePane === pane, pane.activeTab === tab,
                  ToolbarRelayout.keysAreFree(in: host), !tab.isEditingPath, tab.searchText == nil else { return }
            host.makeFirstResponder(table)
        }

        /// Makes the table first responder when its pane became the active one, unless it is
        /// already, or a name, path or search text is being typed.
        private func takeKeys(ifActive index: Int) {
            guard let table, let host = table.window, window.dualPane,
                  window.panes.indices.contains(index), window.panes[index] === pane,
                  host.firstResponder !== table, !(host.firstResponder is NSText), !pane.activeTab.isEditingPath else { return }
            host.makeFirstResponder(table)
        }

        private var fitting = false
        /// Columns chosen in Settings but hidden because the pane is too narrow to read them.
        private var squeezedOut: Set<String> = []

        /// The narrowest a column can be and still be read ("0…:28" says nothing). Below it
        /// the column is hidden until there is room again.
        private static func readable(_ id: String) -> CGFloat {
            switch id {
            case "modified", "created", "added", "lastOpened": return 112
            case "size": return 62
            // "JPEG image" whole; at 72 the most common kinds were cut ("JPEG ima…").
            case "kind": return 100
            case "permissions": return 96
            default: return 60
            }
        }
        /// The same for a column, and never narrower than its header ("Date Last Opened" was cut).
        private func readable(_ column: NSTableColumn) -> CGFloat {
            max(Self.readable(column.identifier.rawValue), ceil(column.headerCell.cellSize.width) + 12)
        }
        /// Name keeps at least this much before a hidden column comes back, so a column does
        /// not flip on and off at one width.
        private static let nameRoomToShowColumn: CGFloat = 180

        /// Widths the user gave the columns by dragging, per pane side. A column squeezed by a
        /// narrow pane grows back to this width when the pane gets wider again. The table's own
        /// autosave keeps only the current, possibly squeezed width.
        private var wantedKey: String { side == 1 ? "detailsWantedWidthsRight" : "detailsWantedWidths" }
        private var wanted: [String: Double] {
            get { UserDefaults.standard.dictionary(forKey: wantedKey) as? [String: Double] ?? [:] }
            set { UserDefaults.standard.set(newValue, forKey: wantedKey) }
        }

        private func wantedWidth(_ column: NSTableColumn) -> CGFloat {
            let id = column.identifier.rawValue
            if let width = wanted[id] { return max(column.minWidth, CGFloat(width)) }
            return max(column.minWidth, DetailsView.defaultWidths[id] ?? column.width)
        }

        /// Keeps the columns exactly as wide as the pane. Name takes or gives the difference
        /// (Finder does the same); when Name is at its minimum, the columns to the right of
        /// `keeping` (the one being dragged) give way, last first. Room that comes back goes
        /// first to the columns that gave way, up to the width the user wants, then to Name.
        func fitName(keeping: NSTableColumn? = nil) {
            guard !fitting else { return }
            for _ in 0..<12 {
                fitOnce(keeping: keeping)
                guard updateSqueezed(keeping: keeping) else { return }
            }
        }

        /// Hides the rightmost column that is narrower than it can be read, or brings back a
        /// hidden one when Name has room to spare. True when a column changed.
        private func updateSqueezed(keeping: NSTableColumn? = nil) -> Bool {
            guard let table, let name = table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("name")) else { return false }
            // The widths set here are Bamboo's, not the user's: without the flag the table's
            // resize callback stored each of them as the width the user wants, so a column that
            // had been hidden came back narrow for good.
            fitting = true
            defer { fitting = false }
            let visible = table.tableColumns.filter { !$0.isHidden && $0 !== name }
            // Not the column being dragged: it would vanish under the pointer.
            if name.width <= name.minWidth + 0.5,
               let column = visible.last(where: { $0 !== keeping && $0.width < readable($0) - 0.5 }) {
                squeezedOut.insert(column.identifier.rawValue)
                column.isHidden = true
                return true
            }
            // A column the table stretched past the width the user wants (it gives the last
            // column what is left over) hands the extra to Name.
            for column in visible where column.width > wantedWidth(column) + 0.5 {
                name.width += column.width - wantedWidth(column)
                column.width = wantedWidth(column)
                return true
            }
            // A column left narrower than the user wants (saved while the pane was narrow) takes
            // its width back from Name, as long as Name keeps room to read.
            for column in visible where column.width < wantedWidth(column) - 0.5 {
                let grow = min(wantedWidth(column) - column.width, name.width - Self.nameRoomToShowColumn)
                if grow >= 1 {
                    column.width += grow
                    name.width -= grow
                    return true
                }
            }
            let candidates = table.tableColumns.filter { $0.isHidden && squeezedOut.contains($0.identifier.rawValue) }
            if let column = candidates.first {
                let need = max(readable(column), min(wantedWidth(column), readable(column) + 20))
                if name.width - need - table.intercellSpacing.width >= Self.nameRoomToShowColumn {
                    squeezedOut.remove(column.identifier.rawValue)
                    column.isHidden = false
                    column.width = need
                    return true
                }
            }
            return false
        }

        private func fitOnce(keeping: NSTableColumn? = nil) {
            guard !fitting, let table, let clip = table.enclosingScrollView?.contentView,
                  let name = table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("name")) else { return }
            let visible = table.tableColumns.indices.filter { !table.tableColumns[$0].isHidden }
            guard let first = visible.first, let last = visible.last else { return }
            fitting = true
            defer { fitting = false }
            table.tile()
            // The inset style leaves the same margin on both sides of the columns.
            let used = table.rect(ofColumn: last).maxX + table.rect(ofColumn: first).minX
            var free = (clip.bounds.width - used).rounded(.down)
            if free > 0, keeping == nil {
                for index in visible where free > 0 {
                    let column = table.tableColumns[index]
                    guard column !== name else { continue }
                    let grow = min(free, wantedWidth(column) - column.width)
                    guard grow > 0 else { continue }
                    column.width += grow
                    free -= grow
                }
            }
            if name !== keeping {
                let target = max(name.minWidth, name.width + free)
                free -= target - name.width
                name.width = target
            }
            guard free < 0 else { return }
            let keepIndex = keeping.map { table.column(withIdentifier: $0.identifier) } ?? -1
            for index in visible.reversed() where index > keepIndex && free < 0 {
                let column = table.tableColumns[index]
                guard column !== name else { continue }
                let target = max(column.minWidth, column.width + free)
                free -= target - column.width
                column.width = target
            }
        }

        /// Dragging a divider: the other columns make room, so everything still fits.
        func tableViewColumnDidResize(_ notification: Notification) {
            guard !fitting, let column = notification.userInfo?["NSTableColumn"] as? NSTableColumn else { return }
            // Only a drag by the user sets the wanted width, not the saved widths being read back.
            if !restoring, column.identifier.rawValue != "name" {
                wanted[column.identifier.rawValue] = Double(column.width)
            }
            fitName(keeping: column)
        }

        /// Double-click on a divider: the column gets as wide as its widest text (Finder does the same).
        func tableView(_ tableView: NSTableView, sizeToFitWidthOfColumn column: Int) -> CGFloat {
            let col = tableView.tableColumns[column]
            // The cells are only measured: no thumbnails for up to 3,000 rows.
            measuring = true
            defer { measuring = false }
            var width = col.headerCell.cellSize.width + 12
            for row in 0..<min(rows.count, 3000) where rows.item(at: row) != nil {
                guard let cell = self.tableView(tableView, viewFor: col, row: row) as? NSTableCellView,
                      let text = cell.textField else { continue }
                var needed = text.intrinsicContentSize.width + 6
                if let image = cell.imageView { needed += (image.constraints.first { $0.firstAttribute == .width }?.constant ?? 16) + 8 }
                width = max(width, needed)
            }
            return max(col.minWidth, ceil(width))
        }

        /// True while cells are made only to measure their text (sizeToFitWidthOfColumn).
        private var measuring = false

        /// Shows the columns chosen in Settings; Date Last Opened only in Recents.
        private func showColumns() {
            guard let table else { return }
            if renaming != nil { changedWhileRenaming = true; return }
            var isRecents = false
            if case .recents = VirtualLocation(tab.url) { isRecents = true }
            let shown = Settings.shared.columns(pane: side)
            for column in table.tableColumns {
                let id = column.identifier.rawValue
                let chosen = id == "name" || (id == "lastOpened" ? isRecents : shown.contains(id))
                if !chosen { squeezedOut.remove(id) }
                let visible = chosen && !squeezedOut.contains(id)
                if column.isHidden == visible { column.isHidden = !visible }
            }
            // Name first, so it is the column that gives up or takes the width.
            let nameIndex = table.column(withIdentifier: NSUserInterfaceItemIdentifier("name"))
            if nameIndex > 0 { table.moveColumn(nameIndex, toColumn: 0) }
            fitName()
        }

        private func showSort(_ order: SortOrder) {
            guard let table else { return }
            let wanted = NSSortDescriptor(key: order.key.rawValue, ascending: order.ascending)
            if table.sortDescriptors.first?.key != wanted.key || table.sortDescriptors.first?.ascending != wanted.ascending {
                table.sortDescriptors = [wanted]
            }
        }

        /// Header right-click: choose which columns are shown.
        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard table != nil else { return }
            for key in Settings.optionalColumns {
                let side = self.side
                let item = ClosureMenuItem(title: key.title) { Settings.shared.toggleColumn(key, pane: side) }
                item.state = Settings.shared.columns(pane: side).contains(key.rawValue) ? .on : .off
                menu.addItem(item)
            }
        }

        private func reload(_ published: [FileItem]) {
            // The tab's list as it is now: its headings belong to that one, not to one still on its way.
            let list = tab.items
            if renaming != nil {
                if tab.url == renamingIn { changedWhileRenaming = true; return }
                // The tab shows another folder now: what was typed belongs to none of its items.
                // Its field serves another row next, so it must not stay open for typing.
                let field = (table?.window?.firstResponder as? NSText)?.delegate as? NSTextField
                renaming = nil
                table?.window?.makeFirstResponder(table)
                field?.isEditable = false
                field?.isSelectable = false
            }
            changedWhileRenaming = false
            let groups = tab.groups
            let next = GroupedRows(itemCount: list.count, groups: groups)
            guard let table else { items = list; rows = next; return }
            // The same files with another size or date: only their rows are drawn again.
            if !list.isEmpty, tab.restoreTop == nil, list.count == items.count, next == rows, zip(list, items).allSatisfy({ $0.url == $1.url }), table.numberOfRows == next.count {
                let changed = IndexSet(list.indices.filter { list[$0] != items[$0] }.map { next.row(of: $0) })
                items = list
                showColumns()
                table.reloadData(forRowIndexes: changed, columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
                applySelection(tab.selection)
                startRenameWhenReady()
                return
            }
            loadingRows = true
            // Only the selection by address counts: rows that are gone made the table report what was left
            // of its old row numbers, read in the new list, and another file was selected (#127).
            syncingSelection = true
            items = list
            rows = next
            // Recents shows when each file was last opened; real folders do not have that column.
            showColumns()
            table.reloadData()
            syncingSelection = false
            applySelection(tab.selection)
            loadingRows = false
            if !list.isEmpty {
                // The selection may have scrolled the list; that was not noted while the rows were loaded.
                if tab.restoreTop == nil, let clip = table.enclosingScrollView?.contentView, clip.window != nil {
                    tab.scrollTop = clip.bounds.origin.y
                    tab.scrollMode = .details
                }
                scrollBackWhenReady()
            }
            startRenameWhenReady()
        }

        private var loadingRows = false

        /// The table of a tab that has just come to the front has no window and no size yet.
        private func scrollBackWhenReady(tries: Int = 40) {
            // The list of the folder that was left may still arrive here: wait for the one it is about.
            guard tab.restoreTop != nil, !tab.isLoading, items.count == tab.items.count else { return }
            let ready = table?.window != nil && (table?.enclosingScrollView?.contentSize.height ?? 0) > 60
            if ready { scrollBack() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
                guard let self else { return }
                guard !tab.isLoading, items.count == tab.items.count else { return }
                if ready || tries == 0 { scrollBack(); tab.restoreTop = nil } else { scrollBackWhenReady(tries: tries - 1) }
            }
        }

        /// To the place the tab or the step of the history had (#43).
        private func scrollBack() {
            guard let top = tab.restoreTop, let table, let scroll = table.enclosingScrollView else { return }
            // The table takes the height of its new rows only when it is laid out.
            table.tile()
            scroll.layoutSubtreeIfNeeded()
            scroll.contentView.scroll(to: scroll.contentView.constrainBoundsRect(NSRect(origin: NSPoint(x: scroll.contentView.bounds.origin.x, y: top), size: scroll.contentView.bounds.size)).origin)
            scroll.reflectScrolledClipView(scroll.contentView)
            tab.scrollTop = scroll.contentView.bounds.origin.y
            tab.scrollMode = .details
        }

        private func applySelection(_ selection: Set<URL>) {
            guard let table, !syncingSelection else { return }
            if renaming != nil { changedWhileRenaming = true; return }
            let chosen = IndexSet(items.indices.filter { selection.contains(items[$0].url) }.map { rows.row(of: $0) })
            if chosen != table.selectedRowIndexes {
                syncingSelection = true
                table.selectRowIndexes(chosen, byExtendingSelection: false)
                if let first = chosen.first { table.scrollRowToVisible(first) }
                syncingSelection = false
            }
        }

        // MARK: Data

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { rows.heading(at: row) != nil }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { rows.item(at: row) != nil }

        func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
            // A heading stays as tall as a line of text, however big the icons are.
            rows.heading(at: row) != nil ? 26 : tableView.rowHeight
        }

        private func headingCell(_ group: ItemGroup, in tableView: NSTableView) -> NSView {
            let cell = tableView.makeView(withIdentifier: .groupHeading, owner: self) as? NSTableCellView ?? {
                let cell = NSTableCellView()
                cell.identifier = .groupHeading
                let text = NSTextField(labelWithString: "")
                text.translatesAutoresizingMaskIntoConstraints = false
                text.lineBreakMode = .byTruncatingTail
                cell.addSubview(text)
                cell.textField = text
                NSLayoutConstraint.activate([
                    text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                    text.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -2),
                    text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                ])
                return cell
            }()
            let text = NSMutableAttributedString(string: group.title, attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold), .foregroundColor: NSColor.labelColor])
            text.append(NSAttributedString(string: "  " + group.count.formatted(), attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor]))
            cell.textField?.attributedStringValue = text
            return cell
        }

        /// The picture tasks of the cells, by cell, so a cell that leaves the screen or is used for another file stops its own.
        private var thumbnailTasks: [ObjectIdentifier: Task<Void, Never>] = [:]

        func cancelThumbnails() {
            for task in thumbnailTasks.values { task.cancel() }
            thumbnailTasks = [:]
        }

        func tableView(_ tableView: NSTableView, didRemove rowView: NSTableRowView, forRow row: Int) {
            for column in 0..<rowView.numberOfColumns {
                guard let cell = rowView.view(atColumn: column) as? NSView else { continue }
                thumbnailTasks[ObjectIdentifier(cell)]?.cancel()
                thumbnailTasks[ObjectIdentifier(cell)] = nil
            }
        }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            tableView.makeView(withIdentifier: .tintedRow, owner: self) as? TintedRowView ?? {
                let view = TintedRowView()
                view.identifier = .tintedRow
                return view
            }()
        }

        private func resizeIcons(_ size: CGFloat) {
            guard let table else { return }
            let height = DetailsView.rowHeight(size)
            guard table.rowHeight != height else { return }
            if renaming != nil { changedWhileRenaming = true; return }
            table.rowHeight = height
            table.reloadData()
            applySelection(tab.selection)
        }

        /// The picture (from 32 points, like Finder's list) and the file's own icon of a name cell, off
        /// the main thread. A row that scrolls away or a cell used for another file cancels it (the
        /// phone or the share is not asked); an answer that still arrives is written only when the cell
        /// still shows that file. A file with a picture does not ask for its real icon.
        private func loadIcons(cell: NSTableCellView, row: Int, item: FileItem, tableView: NSTableView, column id: NSUserInterfaceItemIdentifier) {
            thumbnailTasks[ObjectIdentifier(cell)]?.cancel()
            thumbnailTasks[ObjectIdentifier(cell)] = nil
            guard !measuring, let imageView = cell.imageView else { return }
            let size = Settings.shared.listIconSize
            let url = item.url, modified = item.modified, byteSize = item.size, isDirectory = item.isDirectory
            let wantsPicture = size >= 32 && (url.isFileURL || url.isMTP) && !isDirectory
            guard wantsPicture || url.isFileURL else { return }
            thumbnailTasks[ObjectIdentifier(cell)] = Task { @MainActor [weak self, weak cell] in
                // Only while this cell still shows that row: a cell that scrolled away
                // is used again for another file, which then got this file's picture.
                @MainActor func stillShows() -> Bool {
                    guard !Task.isCancelled, let self, let cell else { return false }
                    let shown = self.item(atRow: row)?.url
                    let cellAtRow = tableView.view(atColumn: tableView.column(withIdentifier: id), row: row, makeIfNecessary: false)
                    return FileIcons.mayWrite(asked: url, shown: shown, cellIsAtRow: cellAtRow === cell)
                }
                var gotPicture = false
                if wantsPicture,
                   let thumb = await Thumbnails.image(for: url, size: size, modified: modified, byteSize: byteSize), stillShows() {
                    imageView.image = thumb
                    gotPicture = true
                }
                guard url.isFileURL, FileIcons.asksForRealIcon(isDirectory: isDirectory, gotPicture: gotPicture) else { return }
                if let icon = await FileIcons.real(path: url.path, modified: modified), stillShows() {
                    imageView.image = item.themedIcon(icon)
                }
            }
        }

        /// A manual reload forgot the real icons: the visible name cells ask again. Only the icon
        /// is touched, so the selection and a name being edited stay.
        private func reloadVisibleIcons() {
            guard let table else { return }
            let column = table.column(withIdentifier: NSUserInterfaceItemIdentifier("name"))
            guard column >= 0 else { return }
            // Every row view the table holds, also those pre-drawn outside the visible rect: they too
            // would keep the old icon until scrolled (BAM-150).
            let identifier = table.tableColumns[column].identifier
            table.enumerateAvailableRowViews { rowView, row in
                guard let item = item(atRow: row), let cell = rowView.view(atColumn: column) as? NSTableCellView else { return }
                loadIcons(cell: cell, row: row, item: item, tableView: table, column: identifier)
            }
        }

        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            if let group = rows.heading(at: row) { return headingCell(group, in: tableView) }
            guard let column, let item = item(atRow: row) else { return nil }
            let id = column.identifier
            let cell = tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView ?? makeCell(id)
            switch id.rawValue {
            case "name":
                cell.textField?.attributedStringValue = FileNameText.make(item)
                // VoiceOver reads the name and the tag names, not the dots drawn before the name.
                // BAM-148: the tags come from the listing, not from a question to the file.
                let tags = item.tags
                cell.textField?.setAccessibilityLabel(tags.isEmpty ? item.displayName
                    : String(localized: "\(item.displayName), tags: \(tags.joined(separator: ", "))", comment: "VoiceOver: a file name, then its tag names"))
                let size = Settings.shared.listIconSize
                // BAM-148: never asks the file while the row is drawn: the real icon when it is in
                // memory, else the type's; the real one follows from `loadIcons`.
                cell.imageView?.image = item.shownIcon
                for c in cell.imageView?.constraints ?? [] where c.firstAttribute == .width || c.firstAttribute == .height { c.constant = size }
                loadIcons(cell: cell, row: row, item: item, tableView: tableView, column: id)
                if tab.isVirtual { cell.toolTip = item.url.deletingLastPathComponent().displayPath }
                // A cell is used again: without this the folder stayed on rows of ordinary folders (#40).
                else { cell.toolTip = item.foundIn }
            case "modified":
                cell.textField?.stringValue = Format.listDate(item.modified)
            case "created":
                cell.textField?.stringValue = Format.listDate(item.created)
            case "added":
                cell.textField?.stringValue = Format.listDate(item.added)
            case "lastOpened":
                cell.textField?.stringValue = Format.listDate(item.lastOpened)
            case "size":
                cell.textField?.stringValue = item.size.map { Format.size.string(fromByteCount: $0) } ?? "--"
            case "permissions":
                cell.textField?.stringValue = item.permissions
            case "owner":
                cell.textField?.stringValue = item.owner
            case "group":
                cell.textField?.stringValue = item.group
            default:
                cell.textField?.stringValue = item.kind
            }
            return cell
        }

        private func makeCell(_ id: NSUserInterfaceItemIdentifier) -> NSTableCellView {
            let cell = NSTableCellView()
            cell.identifier = id
            let text = NSTextField(labelWithString: "")
            // Names keep their start and their extension; for everything else the start says the
            // most ("JPEG im…", not "JP…age").
            text.lineBreakMode = id.rawValue == "name" ? .byTruncatingMiddle : .byTruncatingTail
            // A name cut short shows whole under the pointer.
            text.allowsExpansionToolTips = true
            text.translatesAutoresizingMaskIntoConstraints = false
            text.delegate = self
            cell.addSubview(text)
            cell.textField = text
            if ["modified", "created", "added", "lastOpened"].contains(id.rawValue) {
                // Digits of equal width, so the dates line up under each other.
                text.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            }
            if id.rawValue == "name" {
                let image = NSImageView()
                image.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(image)
                cell.imageView = image
                NSLayoutConstraint.activate([
                    image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                    image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    image.widthAnchor.constraint(equalToConstant: 16),
                    image.heightAnchor.constraint(equalToConstant: 16),
                    text.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 6),
                ])
            } else {
                text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2).isActive = true
                text.textColor = .secondaryLabelColor
                if id.rawValue == "size" { text.alignment = .right }
                // Fixed-width letters so the rwx columns line up from row to row.
                if id.rawValue == "permissions" { text.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize + 1, weight: .regular) }
            }
            NSLayoutConstraint.activate([
                text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
            return cell
        }

        func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? {
            tableColumn?.identifier.rawValue == "name" ? item(atRow: row)?.displayName : nil
        }

        /// True while the table reads its saved columns; the sort it saved is not the folder's.
        private var restoring = false

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard !restoring, let d = tableView.sortDescriptors.first, let key = d.key.flatMap(SortKey.init(rawValue:)) else { return }
            tab.sortOrder = SortOrder(key: key, ascending: d.ascending, foldersFirst: tab.sortOrder.foldersFirst)
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !syncingSelection else { return }
            syncingSelection = true
            tab.selection = Set(selectedURLs)
            syncingSelection = false
            QuickLook.shared.update(selectedURLs)
        }

        var selectedURLs: [URL] {
            guard let table else { return [] }
            return table.selectedRowIndexes.compactMap { item(atRow: $0)?.url }
        }

        @objc func doubleClicked() {
            guard let table, let item = item(atRow: table.clickedRow) else { return }
            tab.open(item)
        }

        func focused() { window.focus(pane) }

        func menu(forRow row: Int) -> NSMenu {
            var chosen: [FileItem] = []
            if item(atRow: row) != nil {
                if let table, !table.selectedRowIndexes.contains(row) {
                    table.selectRowIndexes([row], byExtendingSelection: false)
                }
                chosen = tab.selectedItems
            }
            return FileActions.nsMenu(FileActions.menu(for: chosen, tab: tab, window: window))
        }

        // MARK: Rename (F2, or right after New Folder)

        private func startRenameWhenReady() {
            guard let url = tab.renameRequest, let table, items.contains(where: { $0.url == url }) else { return }
            tab.renameRequest = nil
            if let open = renaming {
                // Rename in the context menu, for the row that is being edited already.
                if open == url { return }
                // Another name is still being typed: it is given to its own file first, and not to this one (#157).
                table.window?.makeFirstResponder(table)
                guard renaming == nil else { return }
            }
            guard let index = items.firstIndex(where: { $0.url == url }) else { return }
            let row = rows.row(of: index)
            let column = table.column(withIdentifier: NSUserInterfaceItemIdentifier("name"))
            guard column >= 0 else { return }
            table.selectRowIndexes([row], byExtendingSelection: false)
            table.scrollRowToVisible(row)
            guard let cell = table.view(atColumn: column, row: row, makeIfNecessary: true) as? NSTableCellView,
                  let field = cell.textField else { return }
            renaming = url
            renamingIn = tab.url
            // Edit the bare name: the tag dots in front are not part of it.
            field.stringValue = url.lastPathComponent
            field.isEditable = true
            field.isSelectable = true
            table.window?.makeFirstResponder(field)
            // No editor, no end of editing: the list must not wait for one.
            guard field.currentEditor() != nil else {
                renaming = nil
                field.isEditable = false
                field.isSelectable = false
                showName(in: field, of: url)
                return
            }
            // Select the name without the extension, like Finder.
            let name = field.stringValue as NSString
            let length = items[index].isBrowsable ? name.length : (NameExtension.stem(name as String) as NSString).length
            field.currentEditor()?.selectedRange = NSRange(location: 0, length: length)
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard let field = obj.object as? NSTextField, let url = renaming else { return }
            renaming = nil
            field.isEditable = false
            field.isSelectable = false
            let movement = obj.userInfo?["NSTextMovement"] as? Int
            if movement == NSTextMovement.cancel.rawValue {
                showName(in: field, of: url)
            } else if let renamed = FileQueue.rename(url, to: field.stringValue, isFolder: items.first(where: { $0.url == url })?.isBrowsable ?? false, failed: { [weak self] in self?.keptName(url) }) {
                tab.selection = [renamed]
            } else {
                showName(in: field, of: url)
            }
            table?.window?.makeFirstResponder(table)
            catchUpAfterRename()
        }

        /// The disk refused the new name: the row shows the old one again.
        private func keptName(_ url: URL) {
            guard let table, let index = items.firstIndex(where: { $0.url == url }) else { return }
            tab.selection = [url]
            let row = rows.row(of: index)
            if let field = (table.view(atColumn: max(0, table.column(withIdentifier: .init("name"))), row: row, makeIfNecessary: false) as? NSTableCellView)?.textField { showName(in: field, of: url) }
        }

        /// The list as it is now, when it changed while a name was typed.
        private func catchUpAfterRename() {
            guard changedWhileRenaming else { return }
            // Not from here: the field that ends its editing is one of the table's own cells.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.renaming == nil, self.changedWhileRenaming else { return }
                self.resizeIcons(Settings.shared.listIconSize)
                self.reload(self.tab.items)
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.cancelOperation(_:)) {
                // The rename is over before the field changes: its end used to take the text put back
                // here, with the characters that stand for the tag dots, for a new name (#158).
                let url = renaming
                renaming = nil
                control.abortEditing()
                if let url, let field = control as? NSTextField {
                    field.isEditable = false
                    field.isSelectable = false
                    showName(in: field, of: url)
                }
                table?.window?.makeFirstResponder(table)
                catchUpAfterRename()
                return true
            }
            return false
        }

        /// After an edit that renamed nothing: the row's own text again, with its tag dots and,
        /// for a folder, its localized name (the field held the name on disk while editing).
        private func showName(in field: NSTextField, of url: URL) {
            if let item = items.first(where: { $0.url == url }) {
                field.attributedStringValue = FileNameText.make(item)
            } else {
                field.stringValue = url.lastPathComponent
            }
        }

        // MARK: Drag and drop

        private let springLoader = SpringLoader()
        /// The folder the drag was last told it would go to. The drop goes there: a list that changed just
        /// before it has another folder in that row (#215).
        private var dropTarget: URL?

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            // As in Finder, only a drag that starts on an icon or a name moves files; from
            // anywhere else in the row it selects rows.
            if let table = tableView as? BambooTableView, !table.pressOnItem { return nil }
            guard let item = item(atRow: row) else { return nil }
            // A server file goes out as a promise: Finder downloads it where it is dropped.
            return item.url.isFileURL ? item.url as NSURL : RemoteDragItem(item)
        }

        func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                       proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
            let folder = op == .on ? item(atRow: row).flatMap { $0.isBrowsable ? $0.url : nil } : nil
            dropTarget = nil
            if tab.isVirtual && folder == nil { springLoader.cancel(); return [] }
            var target = tab.url
            if let folder {
                target = folder
            } else {
                tableView.setDropRow(-1, dropOperation: .on)
            }
            let operation = DropRules.operation(info, into: target)
            // Held over a folder, the drag opens it.
            let over = operation.isEmpty ? nil : folder
            dropTarget = operation.isEmpty ? nil : target
            springLoader.hover(over, stillOver: { [weak self, weak tableView] in
                guard let self, let tableView, let window = tableView.window else { return false }
                // Global location: the window's own is not kept current while a drag session runs.
                let point = window.convertPoint(fromScreen: NSEvent.mouseLocation)
                let hit = tableView.row(at: tableView.convert(point, from: nil))
                return self.item(atRow: hit)?.url == target
            }, open: { [weak self] url in self?.tab?.go(to: url) })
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

/// The name of a file as the tables show it.
@MainActor
enum FileNameText {
    /// Tag dots, then the file name: the colour is the first thing after the icon (David's choice;
    /// Finder puts the dots after the name, where long names push them out of sight).
    static func make(_ item: FileItem) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingMiddle
        let text = NSMutableAttributedString()
        let colors = TagStore.shared.colors(of: item)
        for (i, color) in colors.enumerated() {
            let attachment = NSTextAttachment()
            attachment.image = TagDot.image(color, size: 9)
            attachment.bounds = NSRect(x: 0, y: -0.5, width: 9, height: 9)
            text.append(NSAttributedString(attachment: attachment))
            // Several tags overlap a little, like Finder's stack of dots.
            if i < colors.count - 1 { text.append(NSAttributedString(string: "\u{2009}")) }
        }
        if !colors.isEmpty { text.append(NSAttributedString(string: " ")) }
        text.append(NSAttributedString(string: item.displayName))
        text.addAttributes([
            .foregroundColor: item.isHidden ? NSColor.secondaryLabelColor : NSColor.labelColor,
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
            .paragraphStyle: paragraph,
        ], range: NSRange(location: 0, length: text.length))
        // A find in a folder below: where it lies, after the name.
        if let folder = item.foundIn {
            text.append(NSAttributedString(string: "  " + folder, attributes: [
                .foregroundColor: NSColor.secondaryLabelColor,
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .paragraphStyle: paragraph,
            ]))
        }
        return text
    }
}

/// What a table of files needs from the view it is in (Details, and each column of Columns).
@MainActor
protocol FileTableOwner: AnyObject {
    var tab: TabModel! { get }
    var window: WindowModel! { get }
    var selectedURLs: [URL] { get }
    /// The table took the keyboard.
    func focused()
    func menu(forRow row: Int) -> NSMenu
    /// After every layout of the table.
    func laidOut()
    /// ← and → where they lead somewhere. False: the table does what it always does.
    func step(right: Bool) -> Bool
}

extension FileTableOwner {
    func laidOut() {}
    func step(right: Bool) -> Bool { false }
}

extension DetailsView.Coordinator {
    func laidOut() { fitName() }
}

/// The table with Bamboo's keys, menus, clipboard and Quick Look.
final class BambooTableView: NSTableView {
    weak var coordinator: (any FileTableOwner)?

    /// Every layout pass re-fits the columns: the first one comes after the saved widths are read.
    override func layout() {
        super.layout()
        MainActor.assumeIsolated { coordinator?.laidOut() }
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { MainActor.assumeIsolated { coordinator?.focused() } }
        return ok
    }

    /// Whether the last press landed on an item's icon or name, which drags the files. A press
    /// anywhere else starts a drag that selects rows.
    private(set) var pressOnItem = false

    override func mouseDown(with event: NSEvent) {
        pressOnItem = isOnIconOrName(convert(event.locationInWindow, from: nil))
        super.mouseDown(with: event)
    }

    private func isOnIconOrName(_ point: NSPoint) -> Bool {
        let row = row(at: point), column = column(at: point)
        guard row >= 0, column >= 0, tableColumns[column].identifier.rawValue == "name",
              let cell = view(atColumn: column, row: row, makeIfNecessary: false) as? NSTableCellView else { return false }
        let inCell = cell.convert(point, from: self)
        if let image = cell.imageView, image.frame.insetBy(dx: -2, dy: -2).contains(inCell) { return true }
        guard let text = cell.textField else { return false }
        let width = min(text.attributedStringValue.size().width + 8, text.frame.width)
        return inCell.x >= text.frame.minX - 2 && inCell.x <= text.frame.minX + width
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        return coordinator?.menu(forRow: row)
    }

    override func keyDown(with event: NSEvent) {
        let handled = MainActor.assumeIsolated { () -> Bool in
            guard let c = coordinator, let tab = c.tab else { return false }
            let cmd = event.modifierFlags.contains(.command)
            switch Int(event.keyCode) {
            case 36, 76: tab.openSelection(); return true                       // Return, Enter
            case 125 where cmd: tab.openSelection(); return true                // ⌘↓
            case 126 where cmd: tab.goUp(); return true                         // ⌘↑
            case 51 where cmd, 117 where cmd: FileQueue.trash(c.selectedURLs); return true // ⌘⌫, ⌘ forward delete
            case 123 where event.modifierFlags.isDisjoint(with: [.command, .shift, .option, .control]): return c.step(right: false) // ←
            case 124 where event.modifierFlags.isDisjoint(with: [.command, .shift, .option, .control]): return c.step(right: true)  // →
            case 51: tab.goUp(); return true                                    // ⌫ goes up, like Explorer
            case 120 where event.modifierFlags.contains(.shift): // ⇧F2: the batch rename sheet, for one item too
                if tab.url.isFileURL, !tab.isVirtual, !tab.selectedItems.isEmpty { c.window.batchRename = BatchRenameRequest(tab: tab, items: tab.selectedItems) }
                return true
            // Plain F2 is File > Rename's key and only arrives here with nothing selected.
            case 120: return true
            case 49: // Space
                QuickLook.shared.keyTarget = self
                if tab.url.isRemote { RemoteFiles.quickLook(tab.selectedItems) } else { QuickLook.shared.toggle(c.selectedURLs) }
                return true
            case 96: if let o = c.window.otherTab { FileQueue.shared.copy(c.selectedURLs, to: o.url) }; return true // F5
            case 97: if let o = c.window.otherTab { FileQueue.shared.move(c.selectedURLs, to: o.url) }; return true // F6
            // Plain Tab switches panes; Shift-Tab goes on through the window's controls.
            case 48 where c.window.dualPane && !event.modifierFlags.contains(.shift): c.window.switchPane(); return true
            default: return false
            }
        }
        if !handled { super.keyDown(with: event) }
    }

    // Edit menu: ⌘C, ⌘X, ⌘V reach the table through the responder chain. Edit > Delete moves
    // the selection to the Trash, like ⌘⌫.
    @objc func delete(_ sender: Any?) { MainActor.assumeIsolated { FileQueue.trash(coordinator?.selectedURLs ?? []) } }
    @objc func copy(_ sender: Any?) { MainActor.assumeIsolated { Clipboard.copy(coordinator?.selectedURLs ?? []) } }
    @objc func cut(_ sender: Any?) { MainActor.assumeIsolated { Clipboard.cut(coordinator?.selectedURLs ?? []) } }
    @objc func paste(_ sender: Any?) {
        MainActor.assumeIsolated { if let tab = coordinator?.tab { Clipboard.paste(into: tab.url) } }
    }

    // Quick Look panel control.
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated {
            QuickLook.shared.keyTarget = self
            panel.dataSource = QuickLook.shared
            panel.delegate = QuickLook.shared
        }
    }
    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {}
}

extension NSUserInterfaceItemIdentifier {
    static let tintedRow = NSUserInterfaceItemIdentifier("tintedRow")
    static let groupHeading = NSUserInterfaceItemIdentifier("groupHeading")
}
