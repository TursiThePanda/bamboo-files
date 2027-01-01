import AppKit
import SwiftUI

struct WindowModelKey: FocusedValueKey { typealias Value = WindowModel }

/// What the menus show depends on: the active tab, its folder, selection, view, sort order
/// and how many items it lists. Menu content does not follow @ObservedObject changes reliably (the
/// File menu kept a stale selection until the window changed), but a focused value change
/// always rebuilds BambooCommands. MainView's WindowTitle publishes it.
struct MenuState: Equatable {
    let tab: ObjectIdentifier
    let url: URL
    let selection: Set<URL>
    /// How many of them the list holds. After a batch rename the new names are selected before the
    /// list has them, and the menus stayed without a selection once it did.
    let selectedCount: Int
    let viewMode: ViewMode
    let grouping: GroupKey?
    /// Columns is dimmed where there is no path (a search on a server is told by this alone).
    let canShowColumns: Bool
    /// For the ticks in View > Sort By after a click on a column header.
    let sortOrder: SortOrder
    let itemCount: Int

    @MainActor init(_ tab: TabModel) {
        self.tab = ObjectIdentifier(tab)
        url = tab.url
        selection = tab.selection
        selectedCount = tab.selectedItems.count
        viewMode = tab.shownMode
        grouping = tab.grouping
        canShowColumns = tab.canShowColumns
        sortOrder = tab.sortOrder
        itemCount = tab.items.count
    }
}

struct MenuStateKey: FocusedValueKey { typealias Value = MenuState }

extension FocusedValues {
    var windowModel: WindowModel? {
        get { self[WindowModelKey.self] }
        set { self[WindowModelKey.self] = newValue }
    }
    var menuState: MenuState? {
        get { self[MenuStateKey.self] }
        set { self[MenuStateKey.self] = newValue }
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
/// (Settings, Get Info, Help or no window), and while a sheet is open over it, every item stays in
/// its place, dimmed (Apple's guidelines: disable a command instead of hiding it).
struct BambooCommands: Commands {
    @FocusedValue(\.windowModel) private var front
    private var window: WindowModel? { front?.unlessSheet }
    @FocusedValue(\.menuState) private var state
    @Environment(\.openWindow) private var openWindow

    private static func folder(_ directory: FileManager.SearchPathDirectory) -> URL {
        FileManager.default.urls(for: directory, in: .userDomainMask).first ?? FileManager.default.homeDirectoryForCurrentUser
    }
    /// iCloud Drive's own folder, the one Finder's iCloud Drive item shows.
    private static var iCloudDrive: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
    }

    var body: some Commands {
        CommandGroup(before: .systemServices) {
            // Finder's place for Empty Trash: the app menu, after Settings.
            EmptyTrashCommand()
        }

        // Bamboo's own New Window in place of SwiftUI's: that one takes its name from macOS, and
        // in Czech it read "Nové okno scény Bamboo Files" (new window of the Bamboo Files scene).
        CommandGroup(replacing: .newItem) {
            Button { openWindow(id: "browser") } label: { Label("New Window", systemImage: "macwindow.badge.plus") }
                .keyboardShortcut("n")
            Button { window?.activePane.newTab() } label: { Label("New Tab", systemImage: "plus.square.on.square") }
                .keyboardShortcut("t")
                .disabled(window == nil)
            // Not in Recents, tags or search results: there is no one folder to make it in.
            Button { if let w = window { FileActions.newFolder(in: w.activeTab) } } label: { Label("New Folder", systemImage: "folder.badge.plus") }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(window == nil || window?.activeTab.isVirtual == true)
            Button {
                // ⌃⌘N while a name is typed would move the item being renamed.
                if TextEditing.editor != nil { return }
                if let w = window { FileActions.newFolder(withSelectionIn: w.activeTab) }
            } label: {
                Label("New Folder with Selection", systemImage: "folder.badge.plus")
            }
                .keyboardShortcut("n", modifiers: [.command, .control])
                .disabled(window == nil || state?.selection.isEmpty != false || state?.url.isFileURL != true
                          || window?.activeTab.isVirtual == true)
            Button { if let w = window { FileActions.newTextFile(in: w.activeTab) } } label: { Label("New Text File", systemImage: "doc.badge.plus") }
                .disabled(window == nil || window?.activeTab.isVirtual == true)
            Divider()
            // Everything the context menus offer is in the menu bar too (Apple's guidelines).
            FileCommands(front: window, state: state)
            Divider()
            Button { window?.connect() } label: { Label("Connect to Server…", systemImage: "network") }
                .keyboardShortcut("k")
                .disabled(window == nil)
            Button { openInTerminal() } label: { Label("Open in Terminal", systemImage: "terminal") }
                // ⇧⌘T: ⌥⌘T is the system's Show/Hide Toolbar shortcut.
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(terminalFolder == nil)
            Button {
                if let url = window?.activeTab.url { openWindow(id: "space-map", value: url) }
            } label: { Label("Show Space Map", systemImage: "square.grid.3x3.fill") }
                .disabled(window == nil || window?.activeTab.isVirtual == true || window?.activeTab.url.isFileURL != true)
            Button { window?.activeTab.startSearch() } label: { Label("Search", systemImage: "magnifyingglass") }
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

        // Select All is the system's own item (EditResponder answers it); these two follow it.
        CommandGroup(after: .pasteboard) {
            Button {
                // ⌥⌘A while a name or a path is typed is not for the files behind it.
                if TextEditing.editor != nil { return }
                window?.activeTab.selectNone()
            } label: { Label("Select None", systemImage: ViewActions.Symbol.selectNone) }
                .keyboardShortcut("a", modifiers: [.command, .option])
                .disabled(state?.selection.isEmpty != false)
            Button {
                if TextEditing.editor != nil { return }
                window?.activeTab.invertSelection()
            } label: { Label("Invert Selection", systemImage: ViewActions.Symbol.invert) }
                .disabled((state?.itemCount ?? 0) == 0)
            Divider()
            Button { if let w = window { Clipboard.copyPaths(w.activeTab.selectedURLs.isEmpty ? [w.activeTab.url] : w.activeTab.selectedURLs) } } label: {
                Label("Copy Path", systemImage: "link")
            }
            .keyboardShortcut("c", modifiers: [.command, .option])
            .disabled(window == nil)
            Button { if let w = window { Clipboard.paste(into: w.activeTab.url, forceMove: true) } } label: {
                Label("Move Here", systemImage: "arrow.right.doc.on.clipboard")
            }
            .keyboardShortcut("v", modifiers: [.command, .option])
            .disabled(window == nil || window?.activeTab.isVirtual == true)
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
            // Finder's Go to Folder key opens the same path field.
            Button("Go to Folder…") { NotificationCenter.default.post(name: .editPath, object: window?.activeTab) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(window == nil)
            Divider()
            Button("Home") { window?.open(FileManager.default.homeDirectoryForCurrentUser) }
                .keyboardShortcut("h", modifiers: [.command, .shift])
                .disabled(window == nil)
            Button("Desktop") { window?.open(Self.folder(.desktopDirectory)) }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(window == nil)
            Button("Documents") { window?.open(Self.folder(.documentDirectory)) }
                .keyboardShortcut("o", modifiers: [.command, .shift])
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
            Button("iCloud Drive") { window?.open(Self.iCloudDrive) }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                .disabled(window == nil || !FileManager.default.fileExists(atPath: Self.iCloudDrive.path))
            Button("Trash") { window?.open(TrashStore.shared.url) }
                .disabled(window == nil)
            Divider()
            Button("Add to Favourites") {
                guard let tab = window?.activeTab else { return }
                let folder = tab.selectedItems.first(where: \.isBrowsable)?.url ?? tab.url
                FavoritesStore.shared.add(folder)
            }
            // Finder's Add to Sidebar key; ⌘D duplicates, as in Finder.
            .keyboardShortcut("t", modifiers: [.command, .control])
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
            ViewCommands(front: window, state: state)
        }
    }

    /// The selected folder if there is exactly one, else the folder shown. Nil on FTP, S3 and a phone, which have no shell.
    private var terminalFolder: URL? {
        guard let tab = window?.activeTab else { return nil }
        let selected = tab.selectedItems
        let url = selected.count == 1 && selected[0].isBrowsable ? selected[0].url : tab.url
        return Terminals.canOpen(url) ? url : nil
    }

    private func openInTerminal() {
        if let url = terminalFolder { Terminals.open(url) } else { NSSound.beep() }
    }
}

private struct EmptyTrashCommand: View {
    @ObservedObject private var trash = TrashStore.shared
    var body: some View {
        Button("Empty Trash…") { TrashStore.shared.empty() }
            .keyboardShortcut(.delete, modifiers: [.command, .shift])
            .disabled(!trash.canEmpty)
    }
}

/// File menu: what can be done with the selected items. Finder keeps these in File; Edit is
/// for the clipboard.
private struct FileCommands: View {
    let front: WindowModel?
    private var window: WindowModel? { front?.unlessSheet }
    /// Worked out when it is asked for, so a command acts on the pane that is active when it is chosen.
    private var tab: TabModel? { window?.activeTab }
    /// Not read: a change of it is what rebuilds this menu content (see MenuState).
    let state: MenuState?
    /// Eject follows disks that come and go while the tab stays as it is.
    @ObservedObject private var volumesStore = VolumesStore.shared
    /// The format in the title of Compress to ZIP.
    @ObservedObject private var settings = Settings.shared
    /// The title of Get Info follows the panel.
    @AppStorage("showPreview") private var showPreview = false
    /// Open With gets the file's own apps once the disk has answered.
    @ObservedObject private var openWithApps = OpenWithApps.shared

    private var one: FileItem? { tab.flatMap { $0.selectedItems.count == 1 ? $0.selectedItems[0] : nil } }
    private var remote: Bool { tab?.url.isRemote ?? false }
    private var urls: [URL] { tab?.selectedURLs ?? [] }
    private var none: Bool { urls.isEmpty }
    private var local: Bool { tab?.url.isFileURL ?? false }

    /// What ⌘E ejects, as in Finder: the selected disks, or else the disk the folder is on.
    private var ejectable: [URL] {
        let store = volumesStore
        let volumes = (store.local + store.network).filter { $0.isEjectable || !$0.isLocal || $0.isPhone }.map(\.url)
        let roots = urls.filter { url in volumes.contains { $0.plainPath == url.plainPath } }
        if !roots.isEmpty { return roots }
        guard let folder = tab?.url, folder.isFileURL else { return [] }
        // The innermost one: a disk image mounted inside another ejectable disk is the one meant.
        let around = volumes.filter { folder.path == $0.path || folder.path.hasPrefix($0.path + "/") }
        return around.max { $0.path.count < $1.path.count }.map { [$0] } ?? []
    }

    private var canRotate: Bool { local && !none && (tab?.selectedItems.allSatisfy(ImageViewer.canOfferRotate) ?? false) }

    /// Batch rename for the selection (File > Rename…).
    private func batchRename() {
        // Not in Recents, tags or search results: the items come from many folders there.
        guard let window, let tab, tab.url.isFileURL, !tab.isVirtual, !tab.selectedItems.isEmpty else { return }
        window.batchRename = BatchRenameRequest(tab: tab, items: tab.selectedItems)
    }

    var body: some View {
        Button { tab?.openSelection() } label: { Label("Open", systemImage: "arrow.up.forward.app") }
            .keyboardShortcut("o")
            .disabled(none)
        Button {
            if let tab, let item = tab.selectedItems.first { ImageViewer.open(item, among: tab.items) }
        } label: { Label("Open in Image Viewer", systemImage: "photo") }
            .disabled(!(tab?.selectedItems.count == 1 && tab.map { ImageViewer.isMedia($0.selectedItems[0]) } == true))
        // .disabled on a submenu does not dim it in the menu bar, so with nothing to open it is a
        // plain dimmed item instead.
        if let tab, local, tab.selectedItems.count == 1, !tab.selectedItems[0].isBrowsable {
            Menu {
                ActionMenuContent(actions: FileActions.openWith(tab.selectedItems[0].url))
            } label: { Label("Open With", systemImage: "arrow.up.right.square") }
        } else {
            Button {} label: { Label("Open With", systemImage: "arrow.up.right.square") }
                .disabled(true)
        }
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
        Button {
            guard let tab, let item = one else { return }
            if item.foundIn != nil { tab.showInEnclosingFolder(item) } else {
                tab.go(to: item.url.deletingLastPathComponent())
                tab.selection = [item.url]
            }
        } label: { Label("Show in Enclosing Folder", systemImage: "folder") }
            .disabled(one == nil || !(tab?.isVirtual == true || one?.foundIn != nil))
        Button { if let tab { RemoteFiles.downloadToDownloads(tab.selectedItems) } } label: { Label("Download to Downloads", systemImage: "arrow.down.circle") }
            .disabled(none || !remote)
        Divider()
        Button {
            // ⌘⌫ while typing deletes to the start of the line, never the selection.
            if let editor = TextEditing.editor { editor.deleteToBeginningOfLine(nil); return }
            FileQueue.trash(urls)
        } label: { Label("Move to Trash", systemImage: "trash") }
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(none)
        Button {
            // By the items, not the tab: Recents, a tag and search results list local files.
            if let first = urls.first, !first.isFileURL { RemoteFiles.delete(urls) } else { TrashStore.deletePermanently(urls) }
        } label: { Label("Delete Permanently…", systemImage: "trash.slash") }
            .keyboardShortcut(.delete, modifiers: [.command, .option])
            .disabled(none)
        Button { TrashStore.putBack(urls) } label: { Label("Put Back", systemImage: "arrow.uturn.backward") }
            .disabled(none || !(tab.map { TrashStore.shared.contains($0.url) } ?? false) || !urls.contains(where: PutBack.shared.knows))
        // One item, as in Finder: "Rename" for one item, "Rename 3 Items…" (the batch sheet) for
        // more. ⇧F2 in the file list opens the sheet for one item too.
        Button {
            if TextEditing.editor != nil { return }
            if urls.count > 1 { batchRename() } else if let url = urls.first { tab?.renameRequest = url }
        } label: {
            // One Label with a changing title: a Label swapped for another was not redrawn in the menu.
            Label(urls.count > 1 ? String(localized: "Rename \(urls.count) Items…") : String(localized: "Rename"),
                  systemImage: "pencil")
        }
            .keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(NSF2FunctionKey)!)), modifiers: [])
            .disabled(none || (urls.count > 1 && (!local || tab?.isVirtual == true)))
        Button {
            // ⌘D while a name or path is typed is not for the files.
            if TextEditing.editor != nil { return }
            FileQueue.duplicate(urls)
        } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
            .keyboardShortcut("d")
            .disabled(none || !local)
        Button { if let tab { FileQueue.shared.compress(urls, in: tab.url) } } label: { Label(FileActions.compressTitle, systemImage: "archivebox") }
            .disabled(none || !local)
        Button { if let tab { FileQueue.shared.compressWithOptions(urls, in: tab.url) } } label: { Label("Compress with Options…", systemImage: "archivebox") }
            .disabled(none || !local)
        Button { FileQueue.shared.extract(urls.filter(ArchiveFormat.isArchive)) } label: { Label("Extract Here", systemImage: "arrow.up.bin") }
            .disabled(!urls.contains(where: ArchiveFormat.isArchive))
        Button { ImageViewer.rotateFiles(urls, clockwise: false) } label: { Label("Rotate Left", systemImage: "rotate.left") }.disabled(!canRotate)
        Button { ImageViewer.rotateFiles(urls, clockwise: true) } label: { Label("Rotate Right", systemImage: "rotate.right") }.disabled(!canRotate)
        Button { FileQueue.shared.convertImagesWithOptions(urls) } label: { Label("Convert Image…", systemImage: "photo.on.rectangle") }
            .disabled(!local || !urls.contains(where: ConvertOptions.accepts))
        Divider()
        if let window { OtherPaneCommands(window: window, urls: urls) } else { OtherPaneCommands.dimmed }
        Divider()
        Button { InspectorAccess.toggle() } label: {
            // One Label with a changing title, as for Rename.
            Label(showPreview ? String(localized: "Hide Info") : String(localized: "Get Info"), systemImage: "info.circle")
        }
            .keyboardShortcut("i")
            .disabled(tab == nil)
        Button { if let tab, let one { TimeMachineWork.shared.show(one, in: tab) } } label: { Label("Show Older Versions", systemImage: "clock.arrow.circlepath") }
            .disabled(one == nil || !local || tab?.isVirtual == true)
        Button { if let tab { RemoteFiles.changePermissions(tab.selectedItems) } } label: { Label("Change Permissions…", systemImage: "lock") }
            .disabled(none || !(tab.map { FileActions.canChangePermissions($0.url) } ?? false))
        Button {
            // ⌘E while a path or a search is typed must not take the disk away.
            if TextEditing.editor != nil { return }
            for volume in ejectable { VolumesStore.shared.eject(volume) }
        } label: {
            Label(ejectable.count == 1 ? String(localized: "Eject “\(ejectable[0].lastPathComponent)”") : String(localized: "Eject"),
                  systemImage: "eject")
        }
            .keyboardShortcut("e")
            .disabled(ejectable.isEmpty)
        if local, !none {
            Menu { ActionMenuContent(actions: FileActions.tagActions(urls, known: Dictionary((tab?.selectedItems ?? []).map { ($0.url, $0.tags) }, uniquingKeysWith: { a, _ in a }))) } label: { Label("Tags", systemImage: "tag") }
        } else {
            Button {} label: { Label("Tags", systemImage: "tag") }.disabled(true)
        }
        ShareLink(items: local ? urls : []) { Label("Share…", systemImage: "square.and.arrow.up") }
            .disabled(none || !local)
    }
}

/// File > Copy and Move to Other Pane (F5, F6). They watch the window itself, as PaneToggles
/// does: MenuState is made from the tab and does not change when the second pane opens or
/// closes, so the items stayed dimmed after ⌥⌘2 until the selection changed.
private struct OtherPaneCommands: View {
    @ObservedObject var window: WindowModel
    let urls: [URL]

    var body: some View {
        Button {
            if let o = window.unlessSheet?.otherTab { FileQueue.shared.copy(urls, to: o.url) }
        } label: { Self.copyLabel }
            .keyboardShortcut(Self.f5, modifiers: [])
            .disabled(urls.isEmpty || window.otherTab == nil)
        Button {
            if let o = window.unlessSheet?.otherTab { FileQueue.shared.move(urls, to: o.url) }
        } label: { Self.moveLabel }
            .keyboardShortcut(Self.f6, modifiers: [])
            .disabled(urls.isEmpty || window.otherTab == nil)
        Button {
            if let o = window.unlessSheet?.otherTab { FileQueue.shared.extract(urls.filter(ArchiveFormat.isArchive), to: o.url) }
        } label: { Self.extractLabel }
            .disabled(window.otherTab?.url.isFileURL != true || !urls.contains(where: ArchiveFormat.isArchive))
    }

    /// The same two items with no browser window in front.
    @ViewBuilder static var dimmed: some View {
        Button {} label: { copyLabel }.keyboardShortcut(f5, modifiers: []).disabled(true)
        Button {} label: { moveLabel }.keyboardShortcut(f6, modifiers: []).disabled(true)
        Button {} label: { extractLabel }.disabled(true)
    }

    private static var copyLabel: some View { Label("Copy to Other Pane", systemImage: "doc.on.doc") }
    private static var moveLabel: some View { Label("Move to Other Pane", systemImage: "arrow.right.doc.on.clipboard") }
    private static var extractLabel: some View { Label("Extract to Other Pane", systemImage: "arrow.up.bin") }
    private static let f5 = KeyEquivalent(Character(UnicodeScalar(NSF5FunctionKey)!))
    private static let f6 = KeyEquivalent(Character(UnicodeScalar(NSF6FunctionKey)!))
}

/// View menu items that follow the active tab and the settings.
private struct ViewCommands: View {
    let front: WindowModel?
    private var window: WindowModel? { front?.unlessSheet }
    /// Worked out when it is asked for, so a command acts on the pane that is active when it is chosen.
    private var tab: TabModel? { window?.activeTab }
    /// Not read: a change of it is what rebuilds this menu content (see MenuState).
    let state: MenuState?
    @ObservedObject private var settings = Settings.shared
    @ObservedObject private var keys = DigitShortcuts.shared
    @ObservedObject private var viewer = ViewerFocus.shared

    /// The Picture menu has the same keys while a viewer is in front, and one key can belong to one item only.
    private func unlessViewer(_ key: KeyboardShortcut) -> KeyboardShortcut? { viewer.model == nil ? key : nil }

    /// The tab in front at the moment a command is chosen: a Toggle in the menu bar can keep the action it
    /// was made with, for a pane that is no longer active (see DigitShortcuts.changeView).
    private var live: TabModel? { (NSApp.keyWindow.flatMap { NavigationGestures.windowModel(for: $0) } ?? window)?.activeTab }

    var body: some View {
        ForEach(ViewMode.allCases) { mode in
            Toggle(isOn: Binding(get: { tab?.shownMode == mode }, set: { _ in live?.setViewMode(mode) })) {
                Label(mode.title, systemImage: mode.symbol)
            }
            .keyboardShortcut(unlessViewer(Self.key(mode)))
            .disabled(tab == nil || (mode == .columns && tab?.canShowColumns != true))
        }
        Divider()
        // The same entries as in the header and the context menu. (.disabled on a submenu does not dim
        // it in the menu bar, so one that has nothing to offer is a plain dimmed item.)
        submenu(tab.map(ViewActions.sortBy), String(localized: "Sort By"), ViewActions.Symbol.sort)
        submenu(tab.flatMap { $0.canShowGroups ? ViewActions.groupBy($0) : nil }, String(localized: "Group By"), ViewActions.Symbol.group)
        submenu(tab?.shownMode == .details ? ViewActions.showColumns(pane: window?.activePaneIndex ?? 0) : nil,
                String(localized: "Show Columns"), ViewActions.Symbol.columns)
        Divider()
        Button { if let live { settings.stepIcons(live.shownMode, bigger: true) } } label: { Label("Bigger Icons", systemImage: ViewActions.Symbol.bigger) }
            .keyboardShortcut(unlessViewer(keys.bigger))
            .disabled(tab == nil)
        Button { if let live { settings.stepIcons(live.shownMode, bigger: false) } } label: { Label("Smaller Icons", systemImage: ViewActions.Symbol.smaller) }
            .keyboardShortcut(unlessViewer(KeyboardShortcut("-")))
            .disabled(tab == nil)
        Divider()
        Toggle(isOn: $settings.showHidden) { Label("Hidden Files", systemImage: ViewActions.Symbol.hidden) }
            .keyboardShortcut(".", modifiers: [.command, .shift])
        Divider()
        // Toggles with a checkmark, so the menu says which is on.
        if let window { PaneToggles(window: window) } else {
            Toggle(isOn: .constant(false)) { Label("Two Panes", systemImage: ViewActions.Symbol.twoPanes) }.disabled(true)
            Button("Switch Pane") {}.disabled(true)
            Toggle(isOn: .constant(false)) { Label("Preview", systemImage: ViewActions.Symbol.preview) }.disabled(true)
        }
        Divider()
        Button { live?.reloadByUser() } label: { Label("Reload", systemImage: "arrow.clockwise") }
            .keyboardShortcut(unlessViewer(KeyboardShortcut("r")))
            .disabled(tab == nil)
        Divider()
    }

    private static func key(_ mode: ViewMode) -> KeyboardShortcut {
        switch mode {
        case .icons: return DigitShortcuts.one
        case .details: return DigitShortcuts.two
        case .columns: return DigitShortcuts.three
        case .list: return DigitShortcuts.four
        }
    }

    @ViewBuilder private func submenu(_ action: FileAction?, _ title: String, _ symbol: String) -> some View {
        if let action {
            Menu { ActionMenuContent(actions: action.children) } label: { Label(title, systemImage: symbol) }
        } else {
            Button {} label: { Label(title, systemImage: symbol) }.disabled(true)
        }
    }
}

/// View menu: Two Panes and Preview Pane as checkmark items.
private struct PaneToggles: View {
    @ObservedObject var window: WindowModel
    @AppStorage("showPreview") private var showPreview = false

    var body: some View {
        Toggle(isOn: Binding(get: { window.dualPane }, set: { window.unlessSheet?.dualPane = $0 })) { Label("Two Panes", systemImage: ViewActions.Symbol.twoPanes) }.keyboardShortcut("2", modifiers: [.command, .option])
        Button("Switch Pane") { window.unlessSheet?.switchPane() }
            .keyboardShortcut("`", modifiers: .control)
            .disabled(!window.dualPane)
        Toggle(isOn: $showPreview) { Label("Preview", systemImage: ViewActions.Symbol.preview) }.keyboardShortcut("p", modifiers: [.command, .option])
    }
}

