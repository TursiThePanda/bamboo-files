import AppKit
import Combine
import Quartz
import SwiftUI

/// The details view: an AppKit table, because it stays fast with tens of thousands of rows.
struct DetailsView: NSViewRepresentable {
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
        table.rowHeight = 22
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.doubleClicked)
        table.registerForDraggedTypes([.fileURL])
        table.setDraggingSourceOperationMask([.copy, .move, .link], forLocal: false)
        table.setDraggingSourceOperationMask([.copy, .move], forLocal: true)

        let columns: [(String, String, CGFloat, SortKey)] = [
            ("name", "Name", 320, .name), ("modified", "Date Modified", 170, .modified),
            ("size", "Size", 90, .size), ("kind", "Kind", 150, .kind),
        ]
        for (id, title, width, key) in columns {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            column.minWidth = 60
            column.sortDescriptorPrototype = NSSortDescriptor(key: key.rawValue, ascending: true)
            if id == "size" { column.headerCell.alignment = .right }
            table.addTableColumn(column)
        }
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
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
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
            let key = tab.sortOrder.key.rawValue
            table.sortDescriptors = [NSSortDescriptor(key: key, ascending: tab.sortOrder.ascending)]
        }

        private func reload(_ list: [FileItem]) {
            items = list
            guard let table else { return }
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

        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            guard let column, row < items.count else { return nil }
            let item = items[row]
            let id = column.identifier
            let cell = tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView ?? makeCell(id)
            switch id.rawValue {
            case "name":
                cell.textField?.stringValue = item.name
                cell.imageView?.image = item.icon
                cell.textField?.textColor = item.isHidden ? .secondaryLabelColor : .labelColor
            case "modified":
                cell.textField?.stringValue = item.modified.map { Format.date.string(from: $0) } ?? ""
            case "size":
                cell.textField?.stringValue = item.size.map { Format.size.string(fromByteCount: $0) } ?? "--"
            default:
                cell.textField?.stringValue = item.kind
            }
            return cell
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
            items[row].url as NSURL
        }

        func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                       proposedDropOperation op: NSTableView.DropOperation) -> NSDragOperation {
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
        info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    static func operation(_ info: NSDraggingInfo, into folder: URL) -> NSDragOperation {
        let sources = urls(info)
        guard !sources.isEmpty else { return [] }
        if sources.allSatisfy({ $0.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL }) { return [] }
        if sources.contains(where: { $0.standardizedFileURL == folder.standardizedFileURL }) { return [] }
        return operation(sources: sources, folder: folder, mask: info.draggingSourceOperationMask)
    }

    static func operation(sources: [URL], folder: URL, mask: NSDragOperation) -> NSDragOperation {
        let flags = NSEvent.modifierFlags
        if flags.contains(.option) { return .copy }
        if flags.contains(.command) { return .move }
        let sameVolume = sources.allSatisfy { $0.volumeURL == folder.volumeURL }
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
            case 49: QuickLook.shared.keyTarget = self; QuickLook.shared.toggle(c.selectedURLs); return true // Space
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
