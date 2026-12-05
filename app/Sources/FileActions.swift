import AppKit
import Quartz
import SwiftUI

/// One entry of a context menu, built once and shown by both the details (AppKit) and icon (SwiftUI) views.
struct FileAction {
    var title: String
    var shortcut: String = ""
    var children: [FileAction] = []
    var isSeparator = false
    var handler: (@MainActor () -> Void)?

    static let separator = FileAction(title: "", isSeparator: true)
}

@MainActor
enum FileActions {
    /// Menu for the clicked items, or for the folder background when `items` is empty.
    static func menu(for items: [FileItem], tab: TabModel, window: WindowModel) -> [FileAction] {
        let urls = items.map(\.url)
        var list: [FileAction] = []
        if items.isEmpty {
            list.append(FileAction(title: "New Folder", shortcut: "⇧⌘N") { newFolder(in: tab) })
            list.append(FileAction(title: "New Text File") { newTextFile(in: tab) })
            list.append(.separator)
            list.append(FileAction(title: "Paste", shortcut: "⌘V") { Clipboard.paste(into: tab.url) })
            list.append(.separator)
            list.append(FileAction(title: "Copy Path") { Clipboard.copyPaths([tab.url]) })
            list.append(FileAction(title: "Open in Terminal") { openInTerminal(tab.url) })
            list.append(FileAction(title: Settings.shared.showHidden ? "Hide Hidden Files" : "Show Hidden Files", shortcut: "⇧⌘.") {
                Settings.shared.showHidden.toggle()
            })
            if !FavoritesStore.shared.contains(tab.url) {
                list.append(FileAction(title: "Add Folder to Favourites", shortcut: "⌘D") { FavoritesStore.shared.add(tab.url) })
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
        list.append(FileAction(title: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(urls) })
        list.append(.separator)
        if items.count == 1 {
            list.append(FileAction(title: "Rename", shortcut: "F2") { tab.renameRequest = urls[0] })
        }
        list.append(FileAction(title: "Duplicate") { FileQueue.duplicate(urls) })
        list.append(FileAction(title: "Compress to ZIP") { FileQueue.shared.compress(urls, in: tab.url) })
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
        list.append(FileAction(title: "Move to Trash", shortcut: "⌘⌫") { FileQueue.trash(urls) })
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
        if let url = FileQueue.newFolder(in: tab.url) {
            tab.selection = [url]
            tab.renameRequest = url
        }
    }

    static func newTextFile(in tab: TabModel) {
        if let url = FileQueue.newTextFile(in: tab.url) {
            tab.selection = [url]
            tab.renameRequest = url
        }
    }

    static func openInTerminal(_ url: URL) {
        let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        NSWorkspace.shared.open([url], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
    }

    // MARK: Rendering

    static func nsMenu(_ actions: [FileAction]) -> NSMenu {
        let menu = NSMenu()
        for action in actions {
            if action.isSeparator { menu.addItem(.separator()); continue }
            let item = ClosureMenuItem(title: action.title, handler: action.handler)
            if !action.children.isEmpty {
                item.submenu = nsMenu(action.children)
            }
            if !action.shortcut.isEmpty {
                // Shortcuts are shown as a hint only; the keys themselves are handled by the views.
                let attributed = NSMutableAttributedString(string: action.title)
                attributed.append(NSAttributedString(string: "\t" + action.shortcut, attributes: [.foregroundColor: NSColor.secondaryLabelColor]))
                item.attributedTitle = attributed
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
            } else if !action.children.isEmpty {
                Menu(action.title) { ActionMenuContent(actions: action.children) }
            } else {
                Button(action.shortcut.isEmpty ? action.title : "\(action.title)    \(action.shortcut)") { action.handler?() }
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
        pb.setString(urls.map(\.path).joined(separator: "\n"), forType: .string)
    }

    static func paste(into folder: URL, forceMove: Bool = false) {
        let pb = NSPasteboard.general
        guard let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty else { return }
        let isCut = forceMove || (pb.changeCount == cutChangeCount && Set(urls) == Set(cutURLs))
        if isCut {
            FileQueue.shared.move(urls, to: folder)
            cutURLs = []
        } else {
            FileQueue.shared.copy(urls, to: folder)
        }
    }

    static var canPaste: Bool {
        NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }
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
