import SwiftUI

/// The entries for the view, the sort order, the selection and new items, made in one place. The + and
/// the View button of the header, its ≡ menu and the context menu of a folder's background all show
/// these, so they have the same names, symbols and order (#232). The menu bar has the same entries with
/// their shortcuts (Commands.swift).
@MainActor
enum ViewActions {
    enum Symbol {
        static let select = "checkmark.circle", selectNone = "circle.dashed", invert = "circle.lefthalf.filled"
        static let sort = "arrow.up.arrow.down", group = "square.grid.3x1.below.line.grid.1x2", columns = "tablecells"
        static let bigger = "plus.magnifyingglass", smaller = "minus.magnifyingglass", hidden = "eye.slash"
        static let twoPanes = "rectangle.split.2x1", preview = "sidebar.right", view = "square.grid.2x2"
    }

    /// The + menu.
    static func newItems(_ tab: TabModel) -> [FileAction] {
        var folder = FileAction(title: String(localized: "New Folder"), symbol: "folder.badge.plus")
        var file = FileAction(title: String(localized: "New Text File"), symbol: "doc.badge.plus")
        // Not in Recents, tags or search results: there is no one folder to make it in.
        if !tab.isVirtual {
            folder.handler = { FileActions.newFolder(in: tab) }
            file.handler = { FileActions.newTextFile(in: tab) }
        }
        return [folder, file]
    }

    static func modes(_ tab: TabModel) -> [FileAction] {
        ViewMode.allCases.map { mode in
            var action = FileAction(title: mode.title, isChecked: tab.shownMode == mode, symbol: mode.symbol)
            if mode != .columns || tab.canShowColumns { action.handler = { tab.setViewMode(mode) } }
            return action
        }
    }

    /// Date Last Opened only makes sense in Recents.
    static func sortKeys(_ tab: TabModel) -> [SortKey] {
        if case .recents = VirtualLocation(tab.url) { return SortKey.allCases }
        return SortKey.folderKeys
    }

    static func sortBy(_ tab: TabModel) -> FileAction {
        let order = tab.sortOrder
        var list = sortKeys(tab).map { key in
            FileAction(title: key.title, isChecked: order.key == key) { tab.sortOrder.key = key }
        }
        list += [.separator,
                 FileAction(title: String(localized: "Ascending"), isChecked: order.ascending) { tab.sortOrder.ascending = true },
                 FileAction(title: String(localized: "Descending"), isChecked: !order.ascending) { tab.sortOrder.ascending = false },
                 .separator,
                 FileAction(title: String(localized: "Keep Folders on Top"), isChecked: order.foldersFirst) { tab.sortOrder.foldersFirst.toggle() }]
        return FileAction(title: String(localized: "Sort By"), children: list, symbol: Symbol.sort)
    }

    static func groupBy(_ tab: TabModel) -> FileAction {
        let now = tab.grouping
        var list = [FileAction(title: String(localized: "None", comment: "Group By menu: no groups"), isChecked: now == nil) { tab.setGrouping(nil) }, .separator]
        list += GroupKey.allCases.map { key in
            FileAction(title: key.title, isChecked: now == key) { tab.setGrouping(key) }
        }
        return FileAction(title: String(localized: "Group By", comment: "Menu: split the folder into groups by kind, date…"), children: list, symbol: Symbol.group)
    }

    static func showColumns(pane: Int) -> FileAction {
        FileAction(title: String(localized: "Show Columns", comment: "Menu: which columns the Details view has"), children: Settings.optionalColumns.map { key in
            FileAction(title: key.title, isChecked: Settings.shared.columns(pane: pane).contains(key.rawValue)) {
                Settings.shared.toggleColumn(key, pane: pane)
            }
        }, symbol: Symbol.columns)
    }

    static func sizes(_ tab: TabModel) -> [FileAction] {
        [FileAction(title: String(localized: "Bigger Icons"), symbol: Symbol.bigger) { Settings.shared.stepIcons(tab.shownMode, bigger: true) },
         FileAction(title: String(localized: "Smaller Icons"), symbol: Symbol.smaller) { Settings.shared.stepIcons(tab.shownMode, bigger: false) }]
    }

    static var hiddenFiles: FileAction {
        FileAction(title: String(localized: "Hidden Files"), isChecked: Settings.shared.showHidden, symbol: Symbol.hidden) {
            Settings.shared.showHidden.toggle()
        }
    }

    /// The View button's menu. Groups are for the two views that can draw their headings.
    static func viewMenu(_ tab: TabModel, pane: Int) -> [FileAction] {
        var middle = [sortBy(tab)]
        if tab.canShowGroups { middle.append(groupBy(tab)) }
        if tab.shownMode == .details { middle.append(showColumns(pane: pane)) }
        return modes(tab) + [.separator] + middle + [.separator] + sizes(tab) + [.separator, hiddenFiles]
    }

    static func newTab(_ window: WindowModel) -> FileAction {
        FileAction(title: String(localized: "New Tab"), symbol: "plus.square.on.square") { window.activePane.newTab() }
    }

    static func twoPanes(_ window: WindowModel) -> FileAction {
        FileAction(title: String(localized: "Two Panes"), isChecked: window.dualPane, symbol: Symbol.twoPanes) { window.dualPane.toggle() }
    }

    /// Select > All, None, Invert: only what is shown counts.
    static func select(_ tab: TabModel) -> FileAction {
        var all = FileAction(title: String(localized: "All", comment: "Select menu: select every item"), symbol: Symbol.select)
        var none = FileAction(title: String(localized: "None", comment: "Select menu: select nothing"), symbol: Symbol.selectNone)
        var invert = FileAction(title: String(localized: "Invert", comment: "Select menu: select what is not selected and the other way round"), symbol: Symbol.invert)
        if !tab.items.isEmpty {
            all.handler = { tab.selectAll() }
            invert.handler = { tab.invertSelection() }
        }
        if !tab.selection.isEmpty { none.handler = { tab.selectNone() } }
        return FileAction(title: String(localized: "Select", comment: "Context menu: Select > All, None, Invert"), children: [all, none, invert], symbol: Symbol.select)
    }

    /// View, Sort By, Group By and Show Columns in the context menu of a folder's background.
    static func forBackground(_ tab: TabModel, window: WindowModel) -> [FileAction] {
        let pane = window.panes.firstIndex { $0.tabs.contains { $0 === tab } } ?? window.activePaneIndex
        let view = FileAction(title: String(localized: "View", comment: "Menu and button: how the folder is shown"),
                              children: modes(tab) + [.separator] + sizes(tab) + [.separator, hiddenFiles], symbol: Symbol.view)
        return [view, sortBy(tab)] + (tab.canShowGroups ? [groupBy(tab)] : []) + (tab.shownMode == .details ? [showColumns(pane: pane)] : [])
    }
}
