import AppKit
import Quartz
import SwiftUI
import UniformTypeIdentifiers

/// One entry of a context menu, built once and shown by both the details (AppKit) and icon (SwiftUI) views.
struct FileAction {
    var title: String
    var children: [FileAction] = []
    var isSeparator = false
    /// Shown with a checkmark when true.
    var isChecked: Bool? = nil
    /// A tag: the entry carries the tag's colour. (Told by the title before, so a tag called "Size"
    /// would put its dot on the sort key of that name.)
    var isTag = false
    /// Set on the Share entry: the system share menu for these files.
    var shareURLs: [URL]? = nil
    /// An SF Symbol shown before the title.
    var symbol: String? = nil
    var handler: (@MainActor () -> Void)?

    static var separator: FileAction { FileAction(title: "", isSeparator: true) }
}

@MainActor
enum FileActions {
    /// Get Info, or Hide Info while the inspector is open (David, 2026-12-27).
    private static var getInfo: FileAction {
        FileAction(title: InspectorAccess.title, symbol: "info.circle") { InspectorAccess.toggle() }
    }

    private static var emptyTrash: FileAction {
        guard TrashStore.shared.canEmpty else { return FileAction(title: String(localized: "Empty Trash…"), handler: nil) }
        return FileAction(title: String(localized: "Empty Trash…")) { TrashStore.shared.empty() }
    }

    /// The top of the menu on a folder's background, local or on a server.
    static func folderBasics(_ tab: TabModel, window: WindowModel) -> [FileAction] {
        var paste = FileAction(title: String(localized: "Paste"), handler: nil)
        if Clipboard.canPaste { paste.handler = { Clipboard.paste(into: tab.url) } }
        return ViewActions.newItems(tab) + [.separator, paste, ViewActions.select(tab), .separator]
            + ViewActions.forBackground(tab, window: window) + [.separator, reload(tab)]
    }

    private static func reload(_ tab: TabModel) -> FileAction {
        FileAction(title: String(localized: "Reload"), symbol: "arrow.clockwise") { tab.reloadByUser() }
    }

    /// Menu for the clicked items, or for the folder background when `items` is empty.
    static func menu(for items: [FileItem], tab: TabModel, window: WindowModel) -> [FileAction] {
        withSymbols(tab.url.isRemote ? remoteMenu(for: items, tab: tab, window: window) : localMenu(for: items, tab: tab, window: window))
    }

    /// The system's symbols for the common commands, as in the menu bar and Finder (Apple's
    /// guidelines: use the same icons as the system for Copy, Share, Delete and the like).
    private static func withSymbols(_ list: [FileAction]) -> [FileAction] {
        let symbols: [String: String] = [
            String(localized: "Open", comment: "Context menu: open the selected items"): "arrow.up.forward.app",
            String(localized: "Open With"): "arrow.up.right.square",
            String(localized: "Open in New Tab"): "plus.square.on.square",
            String(localized: "Quick Look"): "eye",
            String(localized: "Show in Finder"): "folder",
            String(localized: "Show in Enclosing Folder"): "folder",
            String(localized: "Open in Terminal"): "terminal",
            String(localized: "Show Space Map", comment: "Context menu: disk usage map of this folder"): "square.grid.3x3.fill",
            String(localized: "Rename"): "pencil",
            String(localized: "Duplicate"): "plus.square.on.square",
            String(localized: "Rotate Left"): "rotate.left",
            String(localized: "Rotate Right"): "rotate.right",
            String(localized: "Show Older Versions", comment: "Context menu: Time Machine versions of the file or folder"): "clock.arrow.circlepath",
            String(localized: "Extract Here"): "arrow.up.bin",
            String(localized: "Extract to Other Pane"): "arrow.up.bin",
            String(localized: "Compress with Options…"): "archivebox",
            String(localized: "Convert Image…", comment: "Context menu: change the format or size of the selected pictures"): "photo.on.rectangle",
            String(localized: "Tags"): "tag",
            String(localized: "Add to Favourites"): "star",
            String(localized: "Add Folder to Favourites"): "star",
            String(localized: "Copy", comment: "Context menu: copy the selected files to the clipboard"): "doc.on.doc",
            String(localized: "Cut"): "scissors",
            String(localized: "Paste"): "doc.on.clipboard",
            String(localized: "Copy Path"): "link",
            String(localized: "Copy Address"): "link",
            String(localized: "Copy to Other Pane"): "doc.on.doc",
            String(localized: "Move to Other Pane"): "arrow.right.doc.on.clipboard",
            String(localized: "Move to Trash"): "trash",
            String(localized: "Delete Permanently…"): "trash.slash",
            String(localized: "Empty Trash…"): "trash",
            String(localized: "Download to Downloads"): "arrow.down.circle",
            String(localized: "Change Permissions…"): "lock",
        ]
        return list.map { action in
            var action = action
            if action.symbol == nil, let symbol = symbols[action.title] { action.symbol = symbol }
            return action
        }
    }

    private static func localMenu(for items: [FileItem], tab: TabModel, window: WindowModel) -> [FileAction] {
        let urls = items.map(\.url)
        var list: [FileAction] = []
        if items.isEmpty && tab.isVirtual {
            return [ViewActions.select(tab), .separator] + ViewActions.forBackground(tab, window: window) + [.separator, reload(tab)]
        }
        if items.isEmpty {
            list += folderBasics(tab, window: window)
            list.append(FileAction(title: String(localized: "Copy Path")) { Clipboard.copyPaths([tab.url]) })
            list.append(getInfo)
            list.append(FileAction(title: String(localized: "Open in Terminal")) { openInTerminal(tab.url) })
            if tab.url.isFileURL {
                list.append(FileAction(title: String(localized: "Show Space Map", comment: "Context menu: disk usage map of this folder")) { SpaceMapLauncher.show(tab.url) })
            }
            if !FavoritesStore.shared.contains(tab.url) {
                list.append(FileAction(title: String(localized: "Add Folder to Favourites")) { FavoritesStore.shared.add(tab.url) })
            }
            if TrashStore.shared.contains(tab.url) {
                list.append(.separator)
                list.append(emptyTrash)
            }
            return list
        }

        list.append(FileAction(title: String(localized: "Open", comment: "Context menu: open the selected items")) { tab.selection = Set(urls); tab.openSelection() })
        if items.count == 1, !items[0].isBrowsable {
            list.append(FileAction(title: String(localized: "Open With"), children: openWith(items[0].url)))
        }
        if items.contains(where: \.isBrowsable) {
            list.append(FileAction(title: String(localized: "Open in New Tab")) {
                for item in items where item.isBrowsable { window.activePane.newTab(item.url) }
            })
        }
        list.append(FileAction(title: String(localized: "Quick Look")) { QuickLook.shared.toggle(urls) })
        if tab.isVirtual {
            list.append(FileAction(title: String(localized: "Show in Enclosing Folder")) {
                tab.go(to: urls[0].deletingLastPathComponent())
                tab.selection = [urls[0]]
            })
        }
        list.append(FileAction(title: String(localized: "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting(urls) })
        if items.count == 1, items[0].isBrowsable {
            list.append(FileAction(title: String(localized: "Open in Terminal")) { openInTerminal(urls[0]) })
            if urls[0].isFileURL, !tab.isVirtual {
                list.append(FileAction(title: String(localized: "Show Space Map", comment: "Context menu: disk usage map of this folder")) { SpaceMapLauncher.show(urls[0]) })
            }
        }
        list.append(.separator)
        if items.count == 1 {
            list.append(FileAction(title: String(localized: "Rename")) { tab.renameRequest = urls[0] })
        }
        if items.count > 1, !tab.isVirtual {
            list.append(FileAction(title: String(localized: "Rename \(items.count) Items…"), symbol: "pencil") { window.batchRename = BatchRenameRequest(tab: tab, items: items) })
        }
        list.append(FileAction(title: String(localized: "Duplicate")) { FileQueue.duplicate(urls) })
        if items.allSatisfy(ImageViewer.canOfferRotate) {
            list.append(FileAction(title: String(localized: "Rotate Left")) { ImageViewer.rotateFiles(urls, clockwise: false) })
            list.append(FileAction(title: String(localized: "Rotate Right")) { ImageViewer.rotateFiles(urls, clockwise: true) })
        }
        list.append(getInfo)
        if items.count == 1, urls[0].isFileURL, !tab.isVirtual {
            list.append(FileAction(title: String(localized: "Show Older Versions", comment: "Context menu: Time Machine versions of the file or folder")) { TimeMachineWork.shared.show(items[0], in: tab) })
        }
        if urls.contains(where: ArchiveFormat.isArchive) {
            let archives = urls.filter(ArchiveFormat.isArchive)
            list.append(FileAction(title: String(localized: "Extract Here")) { FileQueue.shared.extract(archives) })
            if let other = window.otherTab, other.url.isFileURL {
                list.append(FileAction(title: String(localized: "Extract to Other Pane")) { FileQueue.shared.extract(archives, to: other.url) })
            }
        }
        list.append(FileAction(title: compressTitle, symbol: "archivebox") { FileQueue.shared.compress(urls, in: urls[0].deletingLastPathComponent()) })
        list.append(FileAction(title: String(localized: "Compress with Options…")) { FileQueue.shared.compressWithOptions(urls, in: urls[0].deletingLastPathComponent()) })
        if urls.contains(where: ConvertOptions.accepts) {
            list.append(FileAction(title: String(localized: "Convert Image…", comment: "Context menu: change the format or size of the selected pictures")) { FileQueue.shared.convertImagesWithOptions(urls) })
        }
        list.append(FileAction(title: String(localized: "Tags"), children: tagActions(urls, known: Dictionary(items.map { ($0.url, $0.tags) }, uniquingKeysWith: { a, _ in a }))))
        list.append(FileAction(title: String(localized: "Share"), shareURLs: urls))
        if items.count == 1, items[0].isBrowsable, !FavoritesStore.shared.contains(urls[0]) {
            list.append(FileAction(title: String(localized: "Add to Favourites")) { FavoritesStore.shared.add(urls[0]) })
        }
        list.append(.separator)
        list.append(FileAction(title: String(localized: "Copy", comment: "Context menu: copy the selected files to the clipboard")) { Clipboard.copy(urls) })
        list.append(FileAction(title: String(localized: "Cut")) { Clipboard.cut(urls) })
        list.append(FileAction(title: String(localized: "Copy Path")) { Clipboard.copyPaths(urls) })
        if let other = window.otherTab {
            list.append(FileAction(title: String(localized: "Copy to Other Pane")) { FileQueue.shared.copy(urls, to: other.url) })
            list.append(FileAction(title: String(localized: "Move to Other Pane")) { FileQueue.shared.move(urls, to: other.url) })
        }
        list.append(.separator)
        if TrashStore.shared.contains(tab.url) {
            var putBack = FileAction(title: String(localized: "Put Back", comment: "Trash: move the item back to where it was"), symbol: "arrow.uturn.backward", handler: nil)
            if urls.contains(where: PutBack.shared.knows) { putBack.handler = { TrashStore.putBack(urls) } }
            list.append(putBack)
            list.append(FileAction(title: String(localized: "Delete Permanently…")) { TrashStore.deletePermanently(urls) })
            list.append(emptyTrash)
        } else {
            list.append(FileAction(title: String(localized: "Move to Trash")) { FileQueue.trash(urls) })
        }
        return list
    }

    /// The menu in a server folder: only what works over SFTP.
    static func remoteMenu(for items: [FileItem], tab: TabModel, window: WindowModel) -> [FileAction] {
        let urls = items.map(\.url)
        var list: [FileAction] = []
        if items.isEmpty {
            list += folderBasics(tab, window: window)
            list.append(FileAction(title: String(localized: "Copy Address")) { Clipboard.copyPaths([tab.url]) })
            if tab.url.isSFTP {
                list.append(FileAction(title: String(localized: "Open in Terminal")) { openInTerminal(tab.url) })
            }
            return list
        }
        list.append(FileAction(title: String(localized: "Open", comment: "Context menu: open the selected items")) { tab.selection = Set(urls); tab.openSelection() })
        if items.contains(where: \.isBrowsable) {
            list.append(FileAction(title: String(localized: "Open in New Tab")) {
                for item in items where item.isBrowsable { window.activePane.newTab(item.url) }
            })
        }
        if items.count == 1, items[0].isBrowsable, items[0].url.isSFTP {
            list.append(FileAction(title: String(localized: "Open in Terminal")) { openInTerminal(urls[0]) })
        }
        list.append(FileAction(title: String(localized: "Quick Look")) { RemoteFiles.quickLook(items) })
        if items.count == 1, items[0].foundIn != nil {
            list.append(FileAction(title: String(localized: "Show in Enclosing Folder")) { tab.showInEnclosingFolder(items[0]) })
        }
        list.append(FileAction(title: String(localized: "Download to Downloads")) { RemoteFiles.downloadToDownloads(items) })
        list.append(.separator)
        if items.count == 1 {
            list.append(FileAction(title: String(localized: "Rename")) { tab.renameRequest = urls[0] })
        }
        list.append(getInfo)
        if canChangePermissions(tab.url) {
            list.append(FileAction(title: String(localized: "Change Permissions…")) { RemoteFiles.changePermissions(items) })
        }
        list.append(.separator)
        list.append(FileAction(title: String(localized: "Copy", comment: "Context menu: copy the selected files to the clipboard")) { Clipboard.copy(urls) })
        list.append(FileAction(title: String(localized: "Cut")) { Clipboard.cut(urls) })
        list.append(FileAction(title: String(localized: "Copy Address")) { Clipboard.copyPaths(urls) })
        if let other = window.otherTab {
            list.append(FileAction(title: String(localized: "Copy to Other Pane")) { FileQueue.shared.copy(urls, to: other.url) })
            list.append(FileAction(title: String(localized: "Move to Other Pane")) { FileQueue.shared.move(urls, to: other.url) })
        }
        list.append(.separator)
        list.append(FileAction(title: String(localized: "Delete Permanently…")) { RemoteFiles.delete(urls) })
        return list
    }

    /// S3 and phones have none: the command always ended with an error there (#27).
    static func canChangePermissions(_ folder: URL) -> Bool { folder.isSFTP || folder.isFTP }

    /// `known`: the tags the list has read for these files already. The menus are built while the window
    /// draws, and asking the files there held the window when their share did not answer (#101).
    static func tagActions(_ urls: [URL], known: [URL: [String]] = [:]) -> [FileAction] {
        var list = TagStore.shared.tags.map { tag in
            FileAction(title: tag.name, isChecked: urls.allSatisfy { (known[$0] ?? TagStore.tags(of: $0)).contains(tag.name) }, isTag: true) {
                TagStore.toggle(tag.name, on: urls)
            }
        }
        list.append(.separator)
        list.append(FileAction(title: String(localized: "New Tag…")) {
            if let name = Alerts.ask(String(localized: "New tag"), value: "", button: String(localized: "Add", comment: "Button that adds a new tag")) {
                TagStore.shared.addCustom(name)
                TagStore.toggle(name, on: urls)
            }
        })
        return list
    }

    static func openWith(_ url: URL) -> [FileAction] {
        let (apps, defaultApp) = OpenWithApps.shared.apps(for: url)
        var seen = Set<String>()
        let list: [FileAction] = apps.compactMap { app in
            let name = FileManager.default.displayName(atPath: app.path)
            guard seen.insert(name).inserted else { return nil }
            let title = app == defaultApp ? String(localized: "\(name) (default)", comment: "%@ is the name of the app that opens this file by default") : name
            return FileAction(title: title) {
                NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
            }
        }
        return list + (list.isEmpty ? [] : [.separator])
            + [FileAction(title: String(localized: "Other…", comment: "Open With menu: choose an app that is not listed")) { openWithOther(url) }]
    }

    /// Any app, for this one time (#25). Where the choice for good is, is said in the dialog.
    private static func openWithOther(_ url: URL) {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.prompt = String(localized: "Open", comment: "Button: open the file in the chosen app")
        panel.message = String(localized: "Choose an app for “\(url.lastPathComponent)”. To open all files of this type in one app, use Open With in the inspector (⌘I).", comment: "%@ is a file name")
        guard panel.runModal() == .OK, let app = panel.url else { return }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            guard let text = error?.localizedDescription else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { Alerts.error(String(localized: "Could not open “\(url.lastPathComponent)”", comment: "%@ is a file name"), detail: text) }
            }
        }
    }

    /// "Compress to ZIP", in the format chosen in Settings.
    static var compressTitle: String {
        let format = ArchiveFormat(rawValue: Settings.shared.archiveFormat) ?? .zip
        return String(localized: "Compress to \(format.title)", comment: "%@ is an archive format such as ZIP or 7z")
    }

    /// Selects what `make` made and starts its rename, if the tab still shows that folder by then.
    private static func begin(in tab: TabModel, _ make: @escaping @MainActor () async -> URL?) {
        let folder = tab.url
        Task {
            guard let url = await make(), tab.url == folder else { return }
            tab.selection = [url]
            tab.renameRequest = url
        }
    }

    static func newFolder(in tab: TabModel) {
        if tab.url.isRemote { RemoteFiles.newFolder(in: tab); return }
        begin(in: tab) { await FileQueue.newFolder(in: tab.url) }
    }

    static func newFolder(withSelectionIn tab: TabModel) {
        guard tab.url.isFileURL, !tab.isVirtual, !tab.selectedURLs.isEmpty else { return }
        begin(in: tab) { await FileQueue.newFolder(with: tab.selectedURLs, in: tab.url) }
    }

    static func newTextFile(in tab: TabModel) {
        if tab.url.isRemote { RemoteFiles.newTextFile(in: tab); return }
        begin(in: tab) { await FileQueue.newTextFile(in: tab.url) }
    }

    static func openInTerminal(_ url: URL) { Terminals.open(url) }

    // MARK: Rendering

    static func nsMenu(_ actions: [FileAction]) -> NSMenu {
        let menu = NSMenu()
        for action in actions {
            if action.isSeparator { menu.addItem(.separator()); continue }
            if let urls = action.shareURLs {
                // The system's own Share item (AirDrop, Messages, Mail...), the same as in Finder.
                menu.addItem(NSSharingServicePicker(items: urls).standardShareMenuItem)
                continue
            }
            let item = ClosureMenuItem(title: action.title, handler: action.handler)
            if let symbol = action.symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            if let checked = action.isChecked {
                item.state = checked ? .on : .off
                if action.isTag, let color = TagStore.shared.color(for: action.title) { item.image = TagDot.image(color) }
            }
            // macOS 27 hides the pictures of menu items that do not ask for them (tag colours too).
            if #available(macOS 27.0, *), item.image != nil { item.preferredImageVisibility = .visible }
            if !action.children.isEmpty {
                item.submenu = nsMenu(action.children)
            }
            // No key equivalents here: Apple's guidelines keep shortcuts out of context menus and
            // show them in the menu bar, where every one of these commands also is.
            menu.addItem(item)
        }
        return menu
    }
}

/// A menu item that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    private let handler: (@MainActor () -> Void)?
    init(title: String, handler: (@MainActor () -> Void)?) {
        self.handler = handler
        super.init(title: title, action: handler == nil ? nil : #selector(run), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @MainActor @objc private func run() { handler?() }
}

/// SwiftUI version of the same menu, for the icon view.
struct ActionMenuContent: View {
    let actions: [FileAction]
    /// With the pictures, which macOS 27 hides in a menu that does not ask for them (tag colours too), in
    /// the colour of the text as in the details view's menu, not in the window's accent colour.
    var body: some View { entries.labelStyle(.titleAndIcon).tint(.primary) }

    private var entries: some View {
        ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
            if action.isSeparator {
                Divider()
            } else if let urls = action.shareURLs {
                ShareLink(items: urls) { Label("Share", systemImage: "square.and.arrow.up") }
            } else if !action.children.isEmpty {
                Menu { ActionMenuContent(actions: action.children) } label: { label(action) }
            } else if let checked = action.isChecked {
                let binding = Binding(get: { checked }, set: { _ in action.handler?() })
                if action.isTag, let color = TagStore.shared.color(for: action.title) {
                    // Tag entries carry their colour, as in the details view's menu and in Finder.
                    Toggle(isOn: binding) {
                        Label {
                            Text(action.title)
                        } icon: {
                            Image(nsImage: TagDot.image(color)).renderingMode(.original)
                        }
                    }
                } else {
                    Toggle(isOn: binding) { label(action) }.disabled(action.handler == nil)
                }
            } else {
                Button { action.handler?() } label: { label(action) }.disabled(action.handler == nil)
            }
        }
    }

    @ViewBuilder private func label(_ action: FileAction) -> some View {
        if let symbol = action.symbol { Label(action.title, systemImage: symbol) } else { Text(action.title) }
    }
}

/// Copy, cut and paste of files through the system pasteboard (works with Finder too).
@MainActor
enum Clipboard {
    /// Set by Cut: the next paste moves these instead of copying them.
    private static var cutURLs: [URL] = []
    private static var cutChangeCount = -1

    static func copy(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls as [NSURL])
        cutURLs = []
    }

    static func cut(_ urls: [URL]) {
        copy(urls)
        cutURLs = urls
        cutChangeCount = NSPasteboard.general.changeCount
    }

    static func copyPaths(_ urls: [URL]) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(urls.map { $0.isFileURL ? $0.path : $0.displayPath }.joined(separator: "\n"), forType: .string)
    }

    /// Files and sftp:// items on the pasteboard (other web links are left alone).
    static func fileURLs(on pb: NSPasteboard) -> [URL] {
        let urls = pb.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] ?? []
        return urls.filter { $0.isFileURL || $0.isRemote }
    }

    static func paste(into folder: URL, forceMove: Bool = false) {
        guard folder.isFileURL || folder.isRemote else { return }
        let pb = NSPasteboard.general
        let urls = fileURLs(on: pb)
        guard !urls.isEmpty else { return }
        let isCut = forceMove || (pb.changeCount == cutChangeCount && Set(urls) == Set(cutURLs))
        if isCut {
            FileQueue.shared.move(urls, to: folder)
            cutURLs = []
        } else {
            FileQueue.shared.copy(urls, to: folder)
        }
    }

    static var canPaste: Bool { !fileURLs(on: NSPasteboard.general).isEmpty }
}

/// The space bar preview panel.
@MainActor
// Quick Look calls these on the main thread; @preconcurrency checks that at run time.
final class QuickLook: NSObject, @preconcurrency QLPreviewPanelDataSource, @preconcurrency QLPreviewPanelDelegate {
    static let shared = QuickLook()
    private(set) var urls: [URL] = []
    /// The view that gets arrow keys pressed while the panel has focus.
    weak var keyTarget: NSView?

    func toggle(_ urls: [URL]) {
        guard let panel = QLPreviewPanel.shared() else { return }
        if urls.contains(where: { !$0.isFileURL }) {
            // Server files: show local copies (downloaded first when needed).
            if panel.isVisible { panel.orderOut(nil); return }
            RemoteFiles.quickLook(urls.map { url in
                FileItem(remote: url, entry: RemoteEntry(name: url.lastPathComponent, longName: "", attributes: RemoteAttributes()))
            })
            return
        }
        if panel.isVisible {
            panel.orderOut(nil)
            return
        }
        guard !urls.isEmpty else { return }
        self.urls = urls
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    /// Follows the selection while the panel is open.
    func update(_ urls: [URL]) {
        guard let panel = QLPreviewPanel.shared(), panel.isVisible, !urls.isEmpty, urls != self.urls else { return }
        self.urls = urls
        panel.reloadData()
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        urls.count
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        urls[index] as NSURL
    }

    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard event.type == .keyDown, let target = keyTarget else { return false }
        target.keyDown(with: event)
        return true
    }
}

/// Small coloured circles for tags.
enum TagDot {
    @MainActor private static var cache: [NSColor: NSImage] = [:]

    @MainActor
    static func image(_ color: NSColor, size: CGFloat = 10) -> NSImage {
        if let hit = cache[color], hit.size.width == size { return hit }
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).fill()
            return true
        }
        cache[color] = image
        return image
    }
}

/// The apps that can open a file, for the Open With menus.
///
/// macOS answers this from the file itself (its type and the app chosen for this one file), so it asks
/// the disk, and the menus are built while the window draws: with the file on a share that did not answer,
/// the window stood still (#101). The file is asked off the main thread; until it has answered, the menu
/// holds the apps for the type its name says, which needs no disk.
@MainActor
final class OpenWithApps: ObservableObject {
    static let shared = OpenWithApps()
    private init() {}

    private var known: [URL: (apps: [URL], standard: URL?)] = [:]
    private var asked: Set<URL> = []

    func apps(for url: URL) -> (apps: [URL], standard: URL?) {
        if let found = known[url] { return found }
        if asked.insert(url).inserted {
            Task {
                let found = try? await VolumeGate.shared.run(on: url) { (NSWorkspace.shared.urlsForApplications(toOpen: url), NSWorkspace.shared.urlForApplication(toOpen: url)) }
                asked.remove(url)
                guard let found else { return }
                // A few files only: the menus ask for the one selected.
                if known.count > 50 { known.removeAll() }
                known[url] = (found.0, found.1)
                objectWillChange.send()
                // The file may get another app later: asked again the next time it is needed.
                try? await Task.sleep(for: .seconds(30))
                known[url] = nil
            }
        }
        guard let type = UTType(filenameExtension: url.pathExtension) else { return ([], nil) }
        return (NSWorkspace.shared.urlsForApplications(toOpen: type), NSWorkspace.shared.urlForApplication(toOpen: type))
    }
}
