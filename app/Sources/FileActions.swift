import AppKit
import Quartz
import SwiftUI

/// One entry of a context menu, built once and shown by both the details (AppKit) and icon (SwiftUI) views.
struct FileAction {
    var title: String
    var shortcut: String = ""
    var children: [FileAction] = []
    var isSeparator = false
    /// Shown with a checkmark when true (tag menu).
    var isChecked: Bool? = nil
    /// Set on the Share entry: the system share menu for these files.
    var shareURLs: [URL]? = nil
    var handler: (@MainActor () -> Void)?

    static let separator = FileAction(title: "", isSeparator: true)
}

@MainActor
enum FileActions {
    /// Menu for the clicked items, or for the folder background when `items` is empty.
    static func menu(for items: [FileItem], tab: TabModel, window: WindowModel) -> [FileAction] {
        if tab.url.isRemote { return remoteMenu(for: items, tab: tab, window: window) }
        let urls = items.map(\.url)
        var list: [FileAction] = []
        if items.isEmpty && tab.isVirtual {
            list.append(FileAction(title: Settings.shared.showHidden ? "Hide Hidden Files" : "Show Hidden Files", shortcut: "⇧⌘.") {
                Settings.shared.showHidden.toggle()
            })
            return list
        }
        if items.isEmpty {
            list.append(FileAction(title: "New Folder", shortcut: "⇧⌘N") { newFolder(in: tab) })
            list.append(FileAction(title: "New Text File") { newTextFile(in: tab) })
            list.append(.separator)
            list.append(FileAction(title: "Paste", shortcut: "⌘V") { Clipboard.paste(into: tab.url) })
            list.append(.separator)
            list.append(FileAction(title: "Copy Path") { Clipboard.copyPaths([tab.url]) })
            list.append(FileAction(title: "Get Info", shortcut: "⌘I") { InfoWindows.show([FileItem(url: tab.url)]) })
            list.append(FileAction(title: "Open in Terminal", shortcut: "⌥⌘T") { openInTerminal(tab.url) })
            list.append(FileAction(title: Settings.shared.showHidden ? "Hide Hidden Files" : "Show Hidden Files", shortcut: "⇧⌘.") {
                Settings.shared.showHidden.toggle()
            })
            if !FavoritesStore.shared.contains(tab.url) {
                list.append(FileAction(title: "Add Folder to Favourites", shortcut: "⌘D") { FavoritesStore.shared.add(tab.url) })
            }
            if TrashStore.shared.contains(tab.url) {
                list.append(.separator)
                list.append(FileAction(title: "Empty Trash…") { TrashStore.shared.empty() })
            }
            return list
        }

        list.append(FileAction(title: "Open", shortcut: "↩") { tab.selection = Set(urls); tab.openSelection() })
        if items.count == 1, !items[0].isBrowsable {
            list.append(FileAction(title: "Open With", children: openWith(items[0].url)))
        }
        if items.contains(where: \.isBrowsable) {
            list.append(FileAction(title: "Open in New Tab") {
                for item in items where item.isBrowsable { window.activePane.newTab(item.url) }
            })
        }
        list.append(FileAction(title: "Quick Look", shortcut: "Space") { QuickLook.shared.toggle(urls) })
        if tab.isVirtual {
            list.append(FileAction(title: "Show in Enclosing Folder") {
                tab.go(to: urls[0].deletingLastPathComponent())
                tab.selection = [urls[0]]
            })
        }
        list.append(FileAction(title: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(urls) })
        if items.count == 1, items[0].isBrowsable {
            list.append(FileAction(title: "Open in Terminal", shortcut: "⌥⌘T") { openInTerminal(urls[0]) })
        }
        list.append(.separator)
        if items.count == 1 {
            list.append(FileAction(title: "Rename", shortcut: "F2") { tab.renameRequest = urls[0] })
        }
        list.append(FileAction(title: "Duplicate") { FileQueue.duplicate(urls) })
        list.append(FileAction(title: "Get Info", shortcut: "⌘I") { InfoWindows.show(items) })
        if urls.contains(where: ArchiveFormat.isArchive) {
            let archives = urls.filter(ArchiveFormat.isArchive)
            list.append(FileAction(title: "Extract Here") { FileQueue.shared.extract(archives) })
            if let other = window.otherTab, other.url.isFileURL {
                list.append(FileAction(title: "Extract to Other Pane") { FileQueue.shared.extract(archives, to: other.url) })
            }
        }
        let format = ArchiveFormat(rawValue: Settings.shared.archiveFormat) ?? .zip
        list.append(FileAction(title: "Compress to \(format.title)") { FileQueue.shared.compress(urls, in: urls[0].deletingLastPathComponent()) })
        list.append(FileAction(title: "Compress As", children: ArchiveFormat.allCases.map { f in
            FileAction(title: f.title) { FileQueue.shared.compress(urls, in: urls[0].deletingLastPathComponent(), format: f) }
        }))
        list.append(FileAction(title: "Compress…") { FileQueue.shared.compressWithOptions(urls, in: urls[0].deletingLastPathComponent()) })
        list.append(FileAction(title: "Tags", children: tagActions(urls)))
        list.append(FileAction(title: "Share", shareURLs: urls))
        if items.count == 1, items[0].isBrowsable, !FavoritesStore.shared.contains(urls[0]) {
            list.append(FileAction(title: "Add to Favourites", shortcut: "⌘D") { FavoritesStore.shared.add(urls[0]) })
        }
        list.append(.separator)
        list.append(FileAction(title: "Copy", shortcut: "⌘C") { Clipboard.copy(urls) })
        list.append(FileAction(title: "Cut", shortcut: "⌘X") { Clipboard.cut(urls) })
        list.append(FileAction(title: "Copy Path", shortcut: "⌥⌘C") { Clipboard.copyPaths(urls) })
        if let other = window.otherTab {
            list.append(FileAction(title: "Copy to Other Pane", shortcut: "F5") { FileQueue.shared.copy(urls, to: other.url) })
            list.append(FileAction(title: "Move to Other Pane", shortcut: "F6") { FileQueue.shared.move(urls, to: other.url) })
        }
        list.append(.separator)
        if TrashStore.shared.contains(tab.url) {
            list.append(FileAction(title: "Delete Permanently…") { TrashStore.deletePermanently(urls) })
            list.append(FileAction(title: "Empty Trash…") { TrashStore.shared.empty() })
        } else {
            list.append(FileAction(title: "Move to Trash", shortcut: "⌘⌫") { FileQueue.trash(urls) })
        }
        return list
    }

    /// The menu in a server folder: only what works over SFTP.
    static func remoteMenu(for items: [FileItem], tab: TabModel, window: WindowModel) -> [FileAction] {
        let urls = items.map(\.url)
        var list: [FileAction] = []
        let hidden = FileAction(title: Settings.shared.showHidden ? "Hide Hidden Files" : "Show Hidden Files", shortcut: "⇧⌘.") {
            Settings.shared.showHidden.toggle()
        }
        if items.isEmpty {
            list.append(FileAction(title: "New Folder", shortcut: "⇧⌘N") { newFolder(in: tab) })
            list.append(FileAction(title: "New Text File") { newTextFile(in: tab) })
            list.append(.separator)
            list.append(FileAction(title: "Paste", shortcut: "⌘V") { Clipboard.paste(into: tab.url) })
            list.append(.separator)
            list.append(FileAction(title: "Copy Address") { Clipboard.copyPaths([tab.url]) })
            list.append(FileAction(title: "Reload", shortcut: "⌘R") { tab.reload() })
            if tab.url.isSFTP {
                list.append(FileAction(title: "Open in Terminal", shortcut: "⌥⌘T") { openInTerminal(tab.url) })
            }
            list.append(hidden)
            return list
        }
        list.append(FileAction(title: "Open", shortcut: "↩") { tab.selection = Set(urls); tab.openSelection() })
        if items.contains(where: \.isBrowsable) {
            list.append(FileAction(title: "Open in New Tab") {
                for item in items where item.isBrowsable { window.activePane.newTab(item.url) }
            })
        }
        if items.count == 1, items[0].isBrowsable, items[0].url.isSFTP {
            list.append(FileAction(title: "Open in Terminal", shortcut: "⌥⌘T") { openInTerminal(urls[0]) })
        }
        list.append(FileAction(title: "Quick Look", shortcut: "Space") { RemoteFiles.quickLook(items) })
        list.append(FileAction(title: "Download to Downloads") { RemoteFiles.downloadToDownloads(items) })
        list.append(.separator)
        if items.count == 1 {
            list.append(FileAction(title: "Rename", shortcut: "F2") { tab.renameRequest = urls[0] })
        }
        list.append(FileAction(title: "Get Info", shortcut: "⌘I") { InfoWindows.show(items) })
        list.append(FileAction(title: "Change Permissions…") { RemoteFiles.changePermissions(items) })
        list.append(.separator)
        list.append(FileAction(title: "Copy", shortcut: "⌘C") { Clipboard.copy(urls) })
        list.append(FileAction(title: "Cut", shortcut: "⌘X") { Clipboard.cut(urls) })
        list.append(FileAction(title: "Copy Address", shortcut: "⌥⌘C") { Clipboard.copyPaths(urls) })
        if let other = window.otherTab {
            list.append(FileAction(title: "Copy to Other Pane", shortcut: "F5") { FileQueue.shared.copy(urls, to: other.url) })
            list.append(FileAction(title: "Move to Other Pane", shortcut: "F6") { FileQueue.shared.move(urls, to: other.url) })
        }
        list.append(.separator)
        list.append(FileAction(title: "Delete Permanently…", shortcut: "⌘⌫") { RemoteFiles.delete(urls) })
        return list
    }

    static func tagActions(_ urls: [URL]) -> [FileAction] {
        var list = TagStore.shared.tags.map { tag in
            FileAction(title: tag.name, isChecked: urls.allSatisfy { TagStore.tags(of: $0).contains(tag.name) }) {
                TagStore.toggle(tag.name, on: urls)
            }
        }
        list.append(.separator)
        list.append(FileAction(title: "New Tag…") {
            if let name = Alerts.ask("New tag", value: "", button: "Add") {
                TagStore.shared.addCustom(name)
                TagStore.toggle(name, on: urls)
            }
        })
        return list
    }

    static func openWith(_ url: URL) -> [FileAction] {
        let apps = NSWorkspace.shared.urlsForApplications(toOpen: url)
        let defaultApp = NSWorkspace.shared.urlForApplication(toOpen: url)
        var seen = Set<String>()
        return apps.compactMap { app in
            let name = FileManager.default.displayName(atPath: app.path)
            guard seen.insert(name).inserted else { return nil }
            let title = app == defaultApp ? "\(name) (default)" : name
            return FileAction(title: title) {
                NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
            }
        }
    }

    static func newFolder(in tab: TabModel) {
        if tab.url.isRemote { RemoteFiles.newFolder(in: tab); return }
        if let url = FileQueue.newFolder(in: tab.url) {
            tab.selection = [url]
            tab.renameRequest = url
        }
    }

    static func newTextFile(in tab: TabModel) {
        if tab.url.isRemote { RemoteFiles.newTextFile(in: tab); return }
        if let url = FileQueue.newTextFile(in: tab.url) {
            tab.selection = [url]
            tab.renameRequest = url
        }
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
            if let checked = action.isChecked {
                item.state = checked ? .on : .off
                if let color = TagStore.shared.color(for: action.title) { item.image = TagDot.image(color) }
            }
            if !action.children.isEmpty {
                item.submenu = nsMenu(action.children)
            }
            if let key = KeyHint(action.shortcut) {
                // A real key equivalent: macOS draws it right-aligned like in every other menu.
                item.keyEquivalent = key.character
                item.keyEquivalentModifierMask = key.modifiers
            }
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
    @objc private func run() { MainActor.assumeIsolated { handler?() } }
}

/// SwiftUI version of the same menu, for the icon view.
struct ActionMenuContent: View {
    let actions: [FileAction]
    var body: some View {
        ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
            if action.isSeparator {
                Divider()
            } else if let urls = action.shareURLs {
                ShareLink(items: urls) { Label("Share", systemImage: "square.and.arrow.up") }
            } else if !action.children.isEmpty {
                Menu(action.title) { ActionMenuContent(actions: action.children) }
            } else if let checked = action.isChecked {
                let binding = Binding(get: { checked }, set: { _ in action.handler?() })
                if let color = TagStore.shared.color(for: action.title) {
                    // Tag entries carry their colour, as in the details view's menu and in Finder.
                    Toggle(isOn: binding) {
                        Label {
                            Text(action.title)
                        } icon: {
                            Image(nsImage: TagDot.image(color)).renderingMode(.original)
                        }
                    }
                } else {
                    Toggle(action.title, isOn: binding)
                }
            } else {
                if let key = KeyHint(action.shortcut) {
                    Button(action.title) { action.handler?() }
                        .keyboardShortcut(KeyEquivalent(Character(key.character)), modifiers: key.swiftUIModifiers)
                } else {
                    Button(action.title) { action.handler?() }
                }
            }
        }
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
final class QuickLook: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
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
                FileItem(remote: url, entry: SFTPEntry(name: url.lastPathComponent, longName: "", attributes: SFTPAttributes()))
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

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { urls.count }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> QLPreviewItem! {
        MainActor.assumeIsolated { urls[index] as NSURL }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        MainActor.assumeIsolated {
            guard event.type == .keyDown, let target = keyTarget else { return false }
            target.keyDown(with: event)
            return true
        }
    }
}

/// Turns a hint such as "⇧⌘N", "F2" or "Space" into a key equivalent for menus.
struct KeyHint {
    let character: String
    let modifiers: NSEvent.ModifierFlags

    init?(_ hint: String) {
        guard !hint.isEmpty else { return nil }
        var mods: NSEvent.ModifierFlags = []
        var rest = hint
        for (symbol, flag) in [("⌘", NSEvent.ModifierFlags.command), ("⌥", .option), ("⇧", .shift), ("⌃", .control)] {
            if rest.contains(symbol) {
                mods.insert(flag)
                rest = rest.replacingOccurrences(of: symbol, with: "")
            }
        }
        switch rest {
        case "↩": character = "\r"
        case "Space": character = " "
        case "⌫": character = "\u{8}"
        case let f where f.hasPrefix("F") && Int(f.dropFirst()) != nil:
            let n = Int(f.dropFirst())!
            guard let scalar = UnicodeScalar(NSF1FunctionKey + n - 1) else { return nil }
            character = String(Character(scalar))
        default:
            guard rest.count == 1 else { return nil }
            character = rest.lowercased()
        }
        modifiers = mods
    }

    var swiftUIModifiers: EventModifiers {
        var m: EventModifiers = []
        if modifiers.contains(.command) { m.insert(.command) }
        if modifiers.contains(.option) { m.insert(.option) }
        if modifiers.contains(.shift) { m.insert(.shift) }
        if modifiers.contains(.control) { m.insert(.control) }
        return m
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
