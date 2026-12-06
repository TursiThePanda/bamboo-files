import AppKit
import SwiftUI

struct WindowModelKey: FocusedValueKey { typealias Value = WindowModel }

extension FocusedValues {
    var windowModel: WindowModel? {
        get { self[WindowModelKey.self] }
        set { self[WindowModelKey.self] = newValue }
    }
}

/// The field editor while a name, path or search is being typed. The menu bar sees a key
/// equivalent before the text field does, so commands on keys that also edit text (⌘⌫, ⌘↑,
/// F2) hand the key to the field instead.
@MainActor
enum TextEditing {
    static var editor: NSTextView? { NSApp.keyWindow?.firstResponder as? NSTextView }
}

/// Menu bar commands. They act on the window in front. With no browser window in front
/// (Settings, Get Info, Help or no window) every item stays in its place, dimmed (Apple's
/// guidelines: disable a command instead of hiding it).
struct BambooCommands: Commands {
    @FocusedValue(\.windowModel) private var window

    var body: some Commands {
        CommandGroup(before: .systemServices) {
            // Finder's place for Empty Trash: the app menu, after Settings.
            Button("Empty Trash…") { TrashStore.shared.empty() }
                .keyboardShortcut(.delete, modifiers: [.command, .shift])
        }

        CommandGroup(after: .newItem) {
            Button { window?.activePane.newTab() } label: { Label("New Tab", systemImage: "plus.square.on.square") }
                .keyboardShortcut("t")
                .disabled(window == nil)
            Button { if let w = window { FileActions.newFolder(in: w.activeTab) } } label: { Label("New Folder", systemImage: "folder.badge.plus") }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(window == nil)
            Button { if let w = window { FileActions.newTextFile(in: w.activeTab) } } label: { Label("New Text File", systemImage: "doc.badge.plus") }
                .disabled(window == nil)
            Divider()
            // Everything the context menus offer is in the menu bar too (Apple's guidelines).
            ActiveTab(window: window) { FileCommands(window: $0, tab: $1) }
            Divider()
            Button { window?.editingServer = nil; window?.showConnectSheet = true } label: { Label("Connect to Server…", systemImage: "network") }
                .keyboardShortcut("k")
                .disabled(window == nil)
            Button { openInTerminal() } label: { Label("Open in Terminal", systemImage: "terminal") }
                // ⇧⌘T: ⌥⌘T is the system's Show/Hide Toolbar shortcut.
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(window == nil)
            Button { window?.activeTab.startSearch() } label: { Label("Find", systemImage: "magnifyingglass") }
                .keyboardShortcut("f")
                .disabled(window == nil)
        }

        // Close Tab takes Close's place and ⌘W; Close Window closes the window with all its tabs.
        CommandGroup(replacing: .saveItem) {
            Button("Close Tab") {
                guard let w = window else { NSApp.keyWindow?.performClose(nil); return }
                if !w.activePane.closeTab() { NSApp.keyWindow?.performClose(nil) }
            }
            .keyboardShortcut("w")
            Button("Close Window") { NSApp.keyWindow?.performClose(nil) }
                .keyboardShortcut("w", modifiers: [.command, .shift])
        }

        CommandGroup(after: .pasteboard) {
            Button { if let w = window { Clipboard.copyPaths(w.activeTab.selectedURLs.isEmpty ? [w.activeTab.url] : w.activeTab.selectedURLs) } } label: {
                Label("Copy Path", systemImage: "link")
            }
            .keyboardShortcut("c", modifiers: [.command, .option])
            .disabled(window == nil)
            Button { if let w = window { Clipboard.paste(into: w.activeTab.url, forceMove: true) } } label: {
                Label("Move Here", systemImage: "arrow.right.doc.on.clipboard")
            }
            .keyboardShortcut("v", modifiers: [.command, .option])
            .disabled(window == nil)
        }

        CommandMenu("Go") {
            Button("Back") { window?.activeTab.goBack() }.keyboardShortcut("[").disabled(window == nil)
            Button("Forward") { window?.activeTab.goForward() }.keyboardShortcut("]").disabled(window == nil)
            Button("Enclosing Folder") {
                if let editor = TextEditing.editor { editor.moveToBeginningOfDocument(nil); return }
                window?.activeTab.goUp()
            }
            .keyboardShortcut(.upArrow)
            .disabled(window == nil)
            Divider()
            Button("Edit Path…") { NotificationCenter.default.post(name: .editPath, object: window?.activeTab) }
                .keyboardShortcut("l")
                .disabled(window == nil)
            Button("Home") { window?.open(FileManager.default.homeDirectoryForCurrentUser) }
                .keyboardShortcut("h", modifiers: [.command, .shift])
                .disabled(window == nil)
            Button("Recents") { window?.open(VirtualLocation.recents.url) }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(window == nil)
            Button("Downloads") {
                if let url = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first { window?.open(url) }
            }
            .keyboardShortcut("l", modifiers: [.command, .option])
            .disabled(window == nil)
            Button("Applications") { window?.open(URL(fileURLWithPath: "/Applications")) }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                .disabled(window == nil)
            Button("Trash") { window?.open(TrashStore.shared.url) }
                .disabled(window == nil)
            Divider()
            Button("Add to Favourites") {
                guard let tab = window?.activeTab else { return }
                let folder = tab.selectedItems.first(where: \.isBrowsable)?.url ?? tab.url
                FavoritesStore.shared.add(folder)
            }
            .keyboardShortcut("d")
            .disabled(window == nil)
            Divider()
            Button("Next Tab") { window?.activePane.selectTab(offset: 1) }
                .keyboardShortcut(.tab, modifiers: .control)
                .disabled(window == nil)
            Button("Previous Tab") { window?.activePane.selectTab(offset: -1) }
                .keyboardShortcut(.tab, modifiers: [.control, .shift])
                .disabled(window == nil)
        }

        CommandGroup(after: .toolbar) {
            ActiveTab(window: window) { ViewCommands(window: $0, tab: $1) }
        }
    }

    private func openInTerminal() {
        guard let tab = window?.activeTab else { return }
        // The selected folder if there is exactly one, else the folder shown.
        let selected = tab.selectedItems
        let url = selected.count == 1 && selected[0].isBrowsable ? selected[0].url : tab.url
        if Terminals.canOpen(url) { Terminals.open(url) } else { NSSound.beep() }
    }
}

/// Hands the window in front and its active tab to menu items, observing both, so the items
/// follow the selection (a command group alone only sees the window model). With no window
/// the content gets nil and dims itself.
private struct ActiveTab<Content: View>: View {
    let window: WindowModel?
    @ViewBuilder let content: (WindowModel?, TabModel?) -> Content

    var body: some View {
        if let window { WindowObserver(window: window, content: content) } else { content(nil, nil) }
    }

    private struct WindowObserver: View {
        @ObservedObject var window: WindowModel
        let content: (WindowModel?, TabModel?) -> Content
        var body: some View { TabObserver(window: window, tab: window.activeTab, content: content) }
    }

    private struct TabObserver: View {
        let window: WindowModel
        @ObservedObject var tab: TabModel
        let content: (WindowModel?, TabModel?) -> Content
        var body: some View { content(window, tab) }
    }
}

/// File menu: what can be done with the selected items. Finder keeps these in File; Edit is
/// for the clipboard.
private struct FileCommands: View {
    let window: WindowModel?
    let tab: TabModel?

    private var urls: [URL] { tab?.selectedURLs ?? [] }
    private var none: Bool { urls.isEmpty }
    private var local: Bool { tab?.url.isFileURL ?? false }

    /// Batch rename for the selection (File > Rename…).
    private func batchRename() {
        guard let window, let tab, tab.url.isFileURL, !tab.selectedItems.isEmpty else { return }
        window.batchRename = BatchRenameRequest(tab: tab, items: tab.selectedItems)
    }

    var body: some View {
        Button { tab?.openSelection() } label: { Label("Open", systemImage: "arrow.up.forward.app") }
            .keyboardShortcut("o")
            .disabled(none)
        Button {
            if let tab, let item = tab.selectedItems.first { ImageViewer.open(item, among: tab.items) }
        } label: { Label("Open in Image Viewer", systemImage: "photo") }
            .disabled(!(tab?.selectedItems.count == 1 && tab.map { ImageViewer.isImage($0.selectedItems[0]) } == true))
        Menu {
            if let tab, tab.selectedItems.count == 1, !tab.selectedItems[0].isBrowsable, local {
                ActionMenuContent(actions: FileActions.openWith(tab.selectedItems[0].url))
            }
        } label: { Label("Open With", systemImage: "arrow.up.right.square") }
            .disabled(!(local && tab?.selectedItems.count == 1 && tab?.selectedItems.first?.isBrowsable == false))
        Button {
            guard let window, let tab else { return }
            for item in tab.selectedItems where item.isBrowsable { window.activePane.newTab(item.url) }
        } label: { Label("Open in New Tab", systemImage: "plus.square.on.square") }
            .disabled(!(tab?.selectedItems.contains(where: \.isBrowsable) ?? false))
        Button {
            guard let tab else { return }
            if tab.url.isRemote { RemoteFiles.quickLook(tab.selectedItems) } else { QuickLook.shared.toggle(urls) }
        } label: { Label("Quick Look", systemImage: "eye") }
            .keyboardShortcut("y")
            .disabled(none)
        Button { NSWorkspace.shared.activateFileViewerSelecting(urls.isEmpty ? [tab?.url].compactMap { $0 } : urls) } label: {
            Label("Show in Finder", systemImage: "folder")
        }
        .disabled(!local)
        Divider()
        Button {
            // ⌘⌫ while typing deletes to the start of the line, never the selection.
            if let editor = TextEditing.editor { editor.deleteToBeginningOfLine(nil); return }
            FileQueue.trash(urls)
        } label: { Label("Move to Trash", systemImage: "trash") }
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(none)
        Button {
            if let tab, !tab.url.isFileURL { RemoteFiles.delete(urls) } else { TrashStore.deletePermanently(urls) }
        } label: { Label("Delete Permanently…", systemImage: "trash.slash") }
            .keyboardShortcut(.delete, modifiers: [.command, .option])
            .disabled(none)
        Button {
            if TextEditing.editor != nil { return }
            if urls.count > 1 { batchRename() } else if let url = urls.first { tab?.renameRequest = url }
        } label: { Label("Rename", systemImage: "pencil") }
            .keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF2FunctionKey)!)), modifiers: [])
            .disabled(none || (urls.count > 1 && !local))
        Button {
            if TextEditing.editor != nil { return }
            batchRename()
        } label: { Label("Rename…", systemImage: "pencil") }
            .keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF2FunctionKey)!)), modifiers: .shift)
            .disabled(none || !local)
        Button { FileQueue.duplicate(urls) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
            .keyboardShortcut("d", modifiers: [.command, .shift])
            .disabled(none || !local)
        Button { if let tab { FileQueue.shared.compress(urls, in: tab.url) } } label: { Label("Compress", systemImage: "archivebox") }
            .disabled(none || !local)
        Button { if let tab { FileQueue.shared.compressWithOptions(urls, in: tab.url) } } label: { Label("Compress…", systemImage: "archivebox") }
            .disabled(none || !local)
        Button { FileQueue.shared.extract(urls.filter(ArchiveFormat.isArchive)) } label: { Label("Extract Here", systemImage: "arrow.up.bin") }
            .disabled(!urls.contains(where: ArchiveFormat.isArchive))
        Divider()
        Button {
            if let o = window?.otherTab { FileQueue.shared.copy(urls, to: o.url) }
        } label: { Label("Copy to Other Pane", systemImage: "doc.on.doc") }
            .keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF5FunctionKey)!)), modifiers: [])
            .disabled(none || window?.otherTab == nil)
        Button {
            if let o = window?.otherTab { FileQueue.shared.move(urls, to: o.url) }
        } label: { Label("Move to Other Pane", systemImage: "arrow.right.doc.on.clipboard") }
            .keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF6FunctionKey)!)), modifiers: [])
            .disabled(none || window?.otherTab == nil)
        Divider()
        Button {
            guard let tab else { return }
            if !tab.selectedItems.isEmpty { InfoWindows.show(tab.selectedItems) }
            else if tab.url.isFileURL { InfoWindows.show([FileItem(url: tab.url)]) }
        } label: { Label("Get Info", systemImage: "info.circle") }
            .keyboardShortcut("i")
            .disabled(tab == nil)
        Menu {
            if local, !none { ActionMenuContent(actions: FileActions.tagActions(urls)) }
        } label: { Label("Tags", systemImage: "tag") }
            .disabled(none || !local)
        ShareLink(items: local ? urls : []) { Label("Share…", systemImage: "square.and.arrow.up") }
            .disabled(none || !local)
    }
}

/// View menu items that follow the active tab and the settings.
private struct ViewCommands: View {
    let window: WindowModel?
    let tab: TabModel?
    @ObservedObject private var settings = Settings.shared

    var body: some View {
        // Icons ⌘1, list ⌘2, in the order Finder uses.
        Toggle("Icons", isOn: Binding(get: { tab?.viewMode == .icons }, set: { _ in tab?.setViewMode(.icons) }))
            .keyboardShortcut("1")
            .disabled(tab == nil)
        Toggle("Details", isOn: Binding(get: { tab?.viewMode == .details }, set: { _ in tab?.setViewMode(.details) }))
            .keyboardShortcut("2")
            .disabled(tab == nil)
        Button("Bigger Icons") { if let tab { settings.stepIcons(tab.viewMode, bigger: true) } }
            .keyboardShortcut("+")
            .disabled(tab == nil)
        Button("Smaller Icons") { if let tab { settings.stepIcons(tab.viewMode, bigger: false) } }
            .keyboardShortcut("-")
            .disabled(tab == nil)
        Divider()
        // Toggles with a checkmark, so the menu says which is on.
        if let window { PaneToggles(window: window) } else {
            Toggle("Two Panes", isOn: .constant(false)).disabled(true)
            Button("Switch Pane") {}.disabled(true)
            Toggle("Preview Pane", isOn: .constant(false)).disabled(true)
        }
        Button(settings.showHidden ? "Hide Hidden Files" : "Show Hidden Files") { settings.showHidden.toggle() }
            .keyboardShortcut(".", modifiers: [.command, .shift])
        Button("Reload") { tab?.reload() }
            .keyboardShortcut("r")
            .disabled(tab == nil)
        ColumnsMenu(pane: window?.activePaneIndex ?? 0)
            .disabled(tab == nil)
        Menu("Sort By") {
            if let tab {
                Picker("Sort By", selection: Binding(get: { tab.sortOrder.key }, set: { tab.sortOrder.key = $0 })) {
                    ForEach(sortKeys(tab)) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
                Divider()
                Picker("Order", selection: Binding(get: { tab.sortOrder.ascending }, set: { tab.sortOrder.ascending = $0 })) {
                    Text("Ascending").tag(true)
                    Text("Descending").tag(false)
                }
                .pickerStyle(.inline)
                Divider()
                Toggle("Keep Folders on Top", isOn: Binding(get: { tab.sortOrder.foldersFirst }, set: { tab.sortOrder.foldersFirst = $0 }))
            }
        }
        .disabled(tab == nil)
    }

    private func sortKeys(_ tab: TabModel) -> [SortKey] {
        if case .recents = VirtualLocation(tab.url) { return SortKey.allCases }
        return SortKey.folderKeys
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
