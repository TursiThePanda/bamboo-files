import AppKit
import SwiftUI

struct WindowModelKey: FocusedValueKey { typealias Value = WindowModel }

extension FocusedValues {
    var windowModel: WindowModel? {
        get { self[WindowModelKey.self] }
        set { self[WindowModelKey.self] = newValue }
    }
}

/// Menu bar commands. They act on the window in front.
struct BambooCommands: Commands {
    @FocusedValue(\.windowModel) private var window

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("New Tab") { window?.activePane.newTab() }
                .keyboardShortcut("t")
                .disabled(window == nil)
            Button("New Folder") { if let w = window { FileActions.newFolder(in: w.activeTab) } }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(window == nil)
            Button("New Text File") { if let w = window { FileActions.newTextFile(in: w.activeTab) } }
                .disabled(window == nil)
            Divider()
            // Everything the context menus offer is in the menu bar too (Apple's guidelines).
            if let window { FileCommands(window: window) }
            Divider()
            Button("Close Tab") {
                guard let w = window else { return }
                if !w.activePane.closeTab() { NSApp.keyWindow?.performClose(nil) }
            }
            .keyboardShortcut("w")
            Divider()
            Button("Connect to Network Folder…") {
                window?.editingServer = nil
                window?.showConnectSheet = true
            }
            .keyboardShortcut("k")
            .disabled(window == nil)
            Divider()
            // Finder keeps Get Info in the File menu too.
            Button("Get Info") {
                guard let tab = window?.activeTab else { return }
                if !tab.selectedItems.isEmpty { InfoWindows.show(tab.selectedItems) }
                else if tab.url.isFileURL { InfoWindows.show([FileItem(url: tab.url)]) }
            }
            .keyboardShortcut("i")
            .disabled(window == nil)
            Button("Open in Terminal") {
                guard let tab = window?.activeTab else { return }
                // The selected folder if there is exactly one, else the folder shown.
                let selected = tab.selectedItems
                let url = selected.count == 1 && selected[0].isBrowsable ? selected[0].url : tab.url
                if Terminals.canOpen(url) { Terminals.open(url) } else { NSSound.beep() }
            }
            // ⇧⌘T: ⌥⌘T is the system's Show/Hide Toolbar shortcut.
            .keyboardShortcut("t", modifiers: [.command, .shift])
            .disabled(window == nil)
            Button("Find") { window?.activeTab.startSearch() }
                .keyboardShortcut("f")
                .disabled(window == nil)
        }

        CommandGroup(after: .pasteboard) {
            Button("Copy Path") { if let w = window { Clipboard.copyPaths(w.activeTab.selectedURLs.isEmpty ? [w.activeTab.url] : w.activeTab.selectedURLs) } }
                .keyboardShortcut("c", modifiers: [.command, .option])
            Button("Move Here") { if let w = window { Clipboard.paste(into: w.activeTab.url, forceMove: true) } }
                .keyboardShortcut("v", modifiers: [.command, .option])
            Divider()
            // A view of its own, so the items follow the selection (a command group only sees
            // the window model, not changes inside its active tab).
            if let window { SelectionCommands(window: window) }
        }

        CommandMenu("Go") {
            Button("Back") { window?.activeTab.goBack() }.keyboardShortcut("[")
            Button("Forward") { window?.activeTab.goForward() }.keyboardShortcut("]")
            Button("Enclosing Folder") { window?.activeTab.goUp() }.keyboardShortcut(.upArrow)
            Divider()
            Button("Edit Path…") { NotificationCenter.default.post(name: .editPath, object: window?.activeTab) }
                .keyboardShortcut("l")
            Button("Home") { window?.open(FileManager.default.homeDirectoryForCurrentUser) }
                .keyboardShortcut("h", modifiers: [.command, .shift])
            Button("Recents") { window?.open(VirtualLocation.recents.url) }
                .keyboardShortcut("f", modifiers: [.command, .shift])
            Button("Downloads") {
                if let url = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first { window?.open(url) }
            }
            .keyboardShortcut("l", modifiers: [.command, .option])
            Button("Applications") { window?.open(URL(fileURLWithPath: "/Applications")) }
                .keyboardShortcut("a", modifiers: [.command, .shift])
            Divider()
            Button("Add to Favourites") {
                guard let tab = window?.activeTab else { return }
                let folder = tab.selectedItems.first(where: \.isBrowsable)?.url ?? tab.url
                FavoritesStore.shared.add(folder)
            }
            .keyboardShortcut("d")
            Divider()
            Button("Next Tab") { window?.activePane.selectTab(offset: 1) }.keyboardShortcut(.tab, modifiers: .control)
            Button("Previous Tab") { window?.activePane.selectTab(offset: -1) }.keyboardShortcut(.tab, modifiers: [.control, .shift])
        }

        CommandGroup(after: .toolbar) {
            Button("Details") { window?.activeTab.setViewMode(.details) }.keyboardShortcut("1")
            Button("Icons") { window?.activeTab.setViewMode(.icons) }.keyboardShortcut("2")
            Button("Bigger Icons") { if let w = window { Settings.shared.stepIcons(w.activeTab.viewMode, bigger: true) } }
                .keyboardShortcut("+")
            Button("Smaller Icons") { if let w = window { Settings.shared.stepIcons(w.activeTab.viewMode, bigger: false) } }
                .keyboardShortcut("-")
            Divider()
            // Toggles with a checkmark, so the menu says which is on.
            if let window { PaneToggles(window: window) }
            Button(Settings.shared.showHidden ? "Hide Hidden Files" : "Show Hidden Files") { Settings.shared.showHidden.toggle() }
                .keyboardShortcut(".", modifiers: [.command, .shift])
            Button("Reload") { window?.activeTab.reload() }.keyboardShortcut("r")
            ColumnsMenu(pane: window?.activePaneIndex ?? 0)
            Menu("Sort By") {
                ForEach(SortKey.folderKeys) { key in
                    Button(key.title) { window?.activeTab.sortOrder.key = key }
                }
                Divider()
                Button("Ascending") { window?.activeTab.sortOrder.ascending = true }
                Button("Descending") { window?.activeTab.sortOrder.ascending = false }
            }
        }
    }
}

/// View menu: Two Panes and Preview Pane as checkmark items.
private struct PaneToggles: View {
    @ObservedObject var window: WindowModel
    @AppStorage("showPreview") private var showPreview = false

    var body: some View {
        Toggle("Two Panes", isOn: $window.dualPane).keyboardShortcut("2", modifiers: [.command, .option])
        Button("Switch Pane") { window.switchPane() }
            .keyboardShortcut("`", modifiers: .control)
            .disabled(!window.dualPane)
        Toggle("Preview Pane", isOn: $showPreview).keyboardShortcut("p", modifiers: [.command, .option])
    }
}

/// File menu: the commands for the selected items that used to live only in context menus.
private struct FileCommands: View {
    @ObservedObject var window: WindowModel

    var body: some View { TabFileCommands(window: window, tab: window.activeTab) }

    private struct TabFileCommands: View {
        let window: WindowModel
        @ObservedObject var tab: TabModel

        var body: some View {
            Button("Open") { tab.openSelection() }
                .keyboardShortcut("o")
                .disabled(tab.selection.isEmpty)
            Button("Open in New Tab") {
                for item in tab.selectedItems where item.isBrowsable { window.activePane.newTab(item.url) }
            }
            .disabled(!tab.selectedItems.contains(where: \.isBrowsable))
            Button("Quick Look") {
                if tab.url.isRemote { RemoteFiles.quickLook(tab.selectedItems) } else { QuickLook.shared.toggle(tab.selectedURLs) }
            }
            .keyboardShortcut("y")
            .disabled(tab.selection.isEmpty)
        }
    }
}

private struct SelectionCommands: View {
    @ObservedObject var window: WindowModel

    var body: some View { TabCommands(window: window, tab: window.activeTab) }

    private struct TabCommands: View {
        let window: WindowModel
        @ObservedObject var tab: TabModel

        var body: some View {
            Button("Move to Trash") {
                // The menu sees ⌘⌫ before a text field does. While a name, path or search is being
                // typed it means "delete to the start of the line", never "trash the selection".
                if let editor = NSApp.keyWindow?.firstResponder as? NSTextView {
                    editor.deleteToBeginningOfLine(nil)
                    return
                }
                FileQueue.trash(tab.selectedURLs)
            }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(tab.selection.isEmpty)
            Button("Rename") { if let url = tab.selectedURLs.first { tab.renameRequest = url } }
                .keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF2FunctionKey)!)), modifiers: [])
                .disabled(tab.selection.count != 1)
            Button("Duplicate") { FileQueue.duplicate(tab.selectedURLs) }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(tab.selection.isEmpty)
            Button("Compress") { FileQueue.shared.compress(tab.selectedURLs, in: tab.url) }
                .disabled(tab.selection.isEmpty || !tab.url.isFileURL)
            Button("Compress…") { FileQueue.shared.compressWithOptions(tab.selectedURLs, in: tab.url) }
                .disabled(tab.selection.isEmpty || !tab.url.isFileURL)
            Button("Extract Here") { FileQueue.shared.extract(tab.selectedURLs) }
                .disabled(!tab.selectedURLs.contains(where: ArchiveFormat.isArchive))
            Divider()
            Button("Copy to Other Pane") { if let o = window.otherTab { FileQueue.shared.copy(tab.selectedURLs, to: o.url) } }
                .keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF5FunctionKey)!)), modifiers: [])
                .disabled(tab.selection.isEmpty || window.otherTab == nil)
            Button("Move to Other Pane") { if let o = window.otherTab { FileQueue.shared.move(tab.selectedURLs, to: o.url) } }
                .keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF6FunctionKey)!)), modifiers: [])
                .disabled(tab.selection.isEmpty || window.otherTab == nil)
        }
    }
}
