import AppKit
import Combine
import Quartz
import SwiftUI

/// The details view: an AppKit table, because it stays fast with tens of thousands of rows.
struct DetailsView: NSViewRepresentable {
    static func rowHeight(_ iconSize: CGFloat) -> CGFloat { max(22, iconSize + 6) }

    @ObservedObject var tab: TabModel
    let window: WindowModel
    let pane: PaneModel

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let table = BambooTableView()
        table.coordinator = context.coordinator
        table.style = .inset
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.allowsColumnReordering = true
        table.allowsTypeSelect = true
        table.rowHeight = DetailsView.rowHeight(Settings.shared.listIconSize)
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.doubleClicked)
        table.registerForDraggedTypes([.fileURL, .URL, RemoteDragItem.addressType])
        table.setDraggingSourceOperationMask([.copy, .move, .link], forLocal: false)
        table.setDraggingSourceOperationMask([.copy, .move], forLocal: true)

        let columns: [(String, String, CGFloat, SortKey)] = [
            ("name", "Name", 320, .name), ("modified", "Date Modified", 170, .modified),
            ("created", "Date Created", 170, .created), ("added", "Date Added", 170, .added),
            ("lastOpened", "Date Last Opened", 170, .lastOpened),
            ("size", "Size", 90, .size), ("kind", "Kind", 150, .kind),
            ("permissions", "Permissions", 100, .permissions), ("owner", "Owner", 90, .owner),
            ("group", "Group", 90, .group),
        ]
        for (id, title, width, key) in columns {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            // rwxr-xr-x must fit whole: a cut "drw…---" says nothing.
            column.minWidth = id == "permissions" ? 96 : 60
            if id == "permissions" { column.width = max(column.width, 96) }
            column.sortDescriptorPrototype = NSSortDescriptor(key: key.rawValue, ascending: true)
            if id == "size" { column.headerCell.alignment = .right }
            // Name takes whatever width is left, so turning a column on squeezes Name
            // instead of pushing the new column past the right edge (Finder does the same).
            column.resizingMask = id == "name" ? [.autoresizingMask, .userResizingMask] : .userResizingMask
            table.addTableColumn(column)
        }
        let headerMenu = NSMenu()
        headerMenu.delegate = context.coordinator
        table.headerView?.menu = headerMenu
        // Widths and order are saved by the table; which columns show is Settings.columns.
        table.autosaveName = "BambooDetails"
        table.autosaveTableColumns = true

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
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
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSMenuDelegate {
        weak var table: BambooTableView?
        var tab: TabModel!
        var window: WindowModel!
        var pane: PaneModel!
        private var items: [FileItem] = []
        private var bag: [AnyCancellable] = []
        private var syncingSelection = false
        private var renaming: URL?

        func attach(table: BambooTableView, tab: TabModel, window: WindowModel, pane: PaneModel) {
            self.window = window
            self.pane = pane
            guard self.tab !== tab else { return }
            self.table = table
            self.tab = tab
            bag = []
            tab.$items.receive(on: RunLoop.main).sink { [weak self] list in self?.reload(list) }.store(in: &bag)
            tab.$selection.receive(on: RunLoop.main).sink { [weak self] sel in self?.applySelection(sel) }.store(in: &bag)
            tab.$renameRequest.receive(on: RunLoop.main).sink { [weak self] url in
                if url != nil { self?.startRenameWhenReady() }
            }.store(in: &bag)
            tab.$sortOrder.receive(on: RunLoop.main).sink { [weak self] order in self?.showSort(order) }.store(in: &bag)
            Settings.shared.$columns.receive(on: RunLoop.main).sink { [weak self] _ in self?.showColumns() }.store(in: &bag)
            IconTint.shared.$color.receive(on: RunLoop.main).sink { [weak self] _ in
                self?.table?.enumerateAvailableRowViews { row, _ in row.needsDisplay = true }
            }.store(in: &bag)
            Settings.shared.$listIconSize.removeDuplicates().receive(on: RunLoop.main).sink { [weak self] size in self?.resizeIcons(size) }.store(in: &bag)
        }

        /// Shows the columns chosen in Settings; Date Last Opened only in Recents.
        private func showColumns() {
            guard let table else { return }
            var isRecents = false
            if case .recents = VirtualLocation(tab.url) { isRecents = true }
            let shown = Settings.shared.columns
            for column in table.tableColumns {
                let id = column.identifier.rawValue
                let visible = id == "name" || (id == "lastOpened" ? isRecents : shown.contains(id))
                if column.isHidden == visible { column.isHidden = !visible }
            }
            // Name first, so it is the column that gives up or takes the width.
            let nameIndex = table.column(withIdentifier: NSUserInterfaceItemIdentifier("name"))
            if nameIndex > 0 { table.moveColumn(nameIndex, toColumn: 0) }
            table.sizeToFit()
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
                let item = ClosureMenuItem(title: key.title) { Settings.shared.toggleColumn(key) }
                item.state = Settings.shared.columns.contains(key.rawValue) ? .on : .off
                menu.addItem(item)
            }
        }

        private func reload(_ list: [FileItem]) {
            items = list
            guard let table else { return }
            // Recents shows when each file was last opened; real folders do not have that column.
            showColumns()
            table.reloadData()
            applySelection(tab.selection)
            startRenameWhenReady()
        }

        private func applySelection(_ selection: Set<URL>) {
            guard let table, !syncingSelection else { return }
            let rows = IndexSet(items.indices.filter { selection.contains(items[$0].url) })
            if rows != table.selectedRowIndexes {
                syncingSelection = true
                table.selectRowIndexes(rows, byExtendingSelection: false)
                if let first = rows.first { table.scrollRowToVisible(first) }
                syncingSelection = false
            }
        }

        // MARK: Data

        func numberOfRows(in tableView: NSTableView) -> Int { items.count }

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
            table.rowHeight = height
            table.reloadData()
            applySelection(tab.selection)
        }

        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            guard let column, row < items.count else { return nil }
            let item = items[row]
            let id = column.identifier
            let cell = tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView ?? makeCell(id)
            switch id.rawValue {
            case "name":
                cell.textField?.attributedStringValue = nameWithTags(item)
                let size = Settings.shared.listIconSize
                cell.imageView?.image = item.icon
                for c in cell.imageView?.constraints ?? [] where c.firstAttribute == .width || c.firstAttribute == .height { c.constant = size }
                // From 32 points a picture shows what is in the file, like Finder's list.
                if size >= 32, item.url.isFileURL, !item.isDirectory, let imageView = cell.imageView {
                    let url = item.url
                    Task { @MainActor in
                        if let thumb = await Thumbnails.image(for: url, size: size),
                           row < self.items.count, self.items[row].url == url { imageView.image = thumb }
                    }
                }
                if tab.isVirtual { cell.toolTip = item.url.deletingLastPathComponent().displayPath }
            case "modified":
                cell.textField?.stringValue = item.modified.map { Format.date.string(from: $0) } ?? ""
            case "created":
                cell.textField?.stringValue = item.created.map { Format.date.string(from: $0) } ?? ""
            case "added":
                cell.textField?.stringValue = item.added.map { Format.date.string(from: $0) } ?? ""
            case "lastOpened":
                cell.textField?.stringValue = item.lastOpened.map { Format.date.string(from: $0) } ?? ""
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

        /// Tag dots, then the file name: the colour is the first thing after the icon (David's choice;
        /// Finder puts the dots after the name, where long names push them out of sight).
        private func nameWithTags(_ item: FileItem) -> NSAttributedString {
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
            text.append(NSAttributedString(string: item.name))
            text.addAttributes([
                .foregroundColor: item.isHidden ? NSColor.secondaryLabelColor : NSColor.labelColor,
                .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
                .paragraphStyle: paragraph,
            ], range: NSRange(location: 0, length: text.length))
            return text
        }

        private func makeCell(_ id: NSUserInterfaceItemIdentifier) -> NSTableCellView {
            let cell = NSTableCellView()
            cell.identifier = id
            let text = NSTextField(labelWithString: "")
            text.lineBreakMode = .byTruncatingMiddle
            text.translatesAutoresizingMaskIntoConstraints = false
            text.delegate = self
            cell.addSubview(text)
            cell.textField = text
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
            tableColumn?.identifier.rawValue == "name" ? items[row].name : nil
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
            guard let d = tableView.sortDescriptors.first, let key = d.key.flatMap(SortKey.init(rawValue:)) else { return }
            tab.sortOrder = SortOrder(key: key, ascending: d.ascending)
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard let table, !syncingSelection else { return }
            syncingSelection = true
            tab.selection = Set(table.selectedRowIndexes.compactMap { $0 < items.count ? items[$0].url : nil })
            syncingSelection = false
            QuickLook.shared.update(selectedURLs)
        }

        var selectedURLs: [URL] {
            guard let table else { return [] }
            return table.selectedRowIndexes.compactMap { $0 < items.count ? items[$0].url : nil }
        }

        @objc func doubleClicked() {
            guard let table, table.clickedRow >= 0, table.clickedRow < items.count else { return }
            tab.open(items[table.clickedRow])
        }

        func focused() { window.focus(pane) }

        func menu(forRow row: Int) -> NSMenu {
            var chosen: [FileItem] = []
            if row >= 0, row < items.count {
                if let table, !table.selectedRowIndexes.contains(row) {
                    table.selectRowIndexes([row], byExtendingSelection: false)
                }
                chosen = tab.selectedItems
            }
            return FileActions.nsMenu(FileActions.menu(for: chosen, tab: tab, window: window))
        }

        // MARK: Rename (F2, or right after New Folder)

        private func startRenameWhenReady() {
            guard let url = tab.renameRequest, let table,
                  let row = items.firstIndex(where: { $0.url == url }) else { return }
            tab.renameRequest = nil
            let column = table.column(withIdentifier: NSUserInterfaceItemIdentifier("name"))
            guard column >= 0 else { return }
            table.selectRowIndexes([row], byExtendingSelection: false)
            table.scrollRowToVisible(row)
            guard let cell = table.view(atColumn: column, row: row, makeIfNecessary: true) as? NSTableCellView,
                  let field = cell.textField else { return }
            renaming = url
            // Edit the bare name: the tag dots in front are not part of it.
            field.stringValue = url.lastPathComponent
            field.isEditable = true
            field.isSelectable = true
            table.window?.makeFirstResponder(field)
            // Select the name without the extension, like Finder.
            let name = field.stringValue as NSString
            let ext = (name.pathExtension as NSString).length
            let length = items[row].isBrowsable || ext == 0 ? name.length : name.length - ext - 1
            field.currentEditor()?.selectedRange = NSRange(location: 0, length: length)
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard let field = obj.object as? NSTextField, let url = renaming else { return }
            renaming = nil
            field.isEditable = false
            field.isSelectable = false
            let movement = obj.userInfo?["NSTextMovement"] as? Int
            if movement == NSTextMovement.cancel.rawValue {
                field.stringValue = url.lastPathComponent
            } else if let renamed = FileQueue.rename(url, to: field.stringValue) {
                tab.selection = [renamed]
            } else {
                field.stringValue = url.lastPathComponent
            }
            table?.window?.makeFirstResponder(table)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.cancelOperation(_:)) {
                if let url = renaming { (control as? NSTextField)?.stringValue = url.lastPathComponent }
                table?.window?.makeFirstResponder(table)
                return true
            }
            return false
        }

        // MARK: Drag and drop

        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
            // A server file goes out as a promise: Finder downloads it where it is dropped.
            items[row].url.isFileURL ? items[row].url as NSURL : RemoteDragItem(items[row])
        }

        func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                       proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
            if tab.isVirtual && !(op == .on && row < items.count && items[row].isBrowsable) { return [] }
            var target = tab.url
            if op == .on, row < items.count, items[row].isBrowsable {
                target = items[row].url
            } else {
                tableView.setDropRow(-1, dropOperation: .on)
            }
            return DropRules.operation(info, into: target)
        }

        func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                       dropOperation: NSTableView.DropOperation) -> Bool {
            let target = (row >= 0 && row < items.count && items[row].isBrowsable) ? items[row].url : tab.url
            return DropRules.perform(info, into: target)
        }
    }
}

/// Finder's rules: same disk moves, another disk copies; ⌥ forces copy, ⌘ forces move.
@MainActor
enum DropRules {
    static func urls(_ info: NSDraggingInfo) -> [URL] {
        let pb = info.draggingPasteboard
        // Server files dragged inside Bamboo carry their address in Bamboo's own type.
        let remote = (pb.pasteboardItems ?? []).compactMap { $0.string(forType: RemoteDragItem.addressType) }.compactMap(URL.init(string:))
        if !remote.isEmpty { return remote }
        return Clipboard.fileURLs(on: pb)
    }

    static func operation(_ info: NSDraggingInfo, into folder: URL) -> NSDragOperation {
        let sources = urls(info)
        guard !sources.isEmpty else { return [] }
        if sources.allSatisfy({ $0.deletingLastPathComponent().normalized == folder.normalized }) { return [] }
        if sources.contains(where: { $0.normalized == folder.normalized }) { return [] }
        return operation(sources: sources, folder: folder, mask: info.draggingSourceOperationMask)
    }

    static func operation(sources: [URL], folder: URL, mask: NSDragOperation) -> NSDragOperation {
        let flags = NSEvent.modifierFlags
        if flags.contains(.option) { return .copy }
        if flags.contains(.command) { return .move }
        // Same disk (or same server) moves; anything else copies.
        let sameVolume = sources.allSatisfy { src in
            if src.isFileURL && folder.isFileURL { return src.volumeURL == folder.volumeURL }
            return !src.isFileURL && !folder.isFileURL && SFTPTarget(src)?.key == SFTPTarget(folder)?.key
        }
        if sameVolume && mask.contains(.move) { return .move }
        return .copy
    }

    static func perform(_ info: NSDraggingInfo, into folder: URL) -> Bool {
        let sources = urls(info)
        guard !sources.isEmpty else { return false }
        let op = operation(sources: sources, folder: folder, mask: info.draggingSourceOperationMask)
        if op == .move { FileQueue.shared.move(sources, to: folder) } else { FileQueue.shared.copy(sources, to: folder) }
        return true
    }
}

/// The table with Bamboo's keys, menus, clipboard and Quick Look.
final class BambooTableView: NSTableView {
    weak var coordinator: DetailsView.Coordinator?

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { MainActor.assumeIsolated { coordinator?.focused() } }
        return ok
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
            case 51 where cmd, 117: FileQueue.trash(c.selectedURLs); return true // ⌘⌫, forward delete
            case 51: tab.goUp(); return true                                    // ⌫ goes up, like Explorer
            case 120: if let u = c.selectedURLs.first { tab.renameRequest = u }; return true // F2
            case 49: // Space
                QuickLook.shared.keyTarget = self
                if tab.url.isRemote { RemoteFiles.quickLook(tab.selectedItems) } else { QuickLook.shared.toggle(c.selectedURLs) }
                return true
            case 96: if let o = c.window.otherTab { FileQueue.shared.copy(c.selectedURLs, to: o.url) }; return true // F5
            case 97: if let o = c.window.otherTab { FileQueue.shared.move(c.selectedURLs, to: o.url) }; return true // F6
            case 48 where c.window.dualPane: c.window.switchPane(); return true // Tab
            default: return false
            }
        }
        if !handled { super.keyDown(with: event) }
    }

    // Edit menu: ⌘C, ⌘X, ⌘V reach the table through the responder chain.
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
}
