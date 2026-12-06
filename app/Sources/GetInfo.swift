import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Get Info (⌘I): one small window per selection, like Finder's. Shows what Bamboo knows about the
/// items, counts the size of folders, and lets the permissions and the default app be changed.
@MainActor
enum InfoWindows {
    private static var open: [NSWindow] = []

    static func show(_ items: [FileItem]) {
        guard !items.isEmpty else { return }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 640),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = items.count == 1
            ? String(localized: "\(items[0].name) Info", comment: "Get Info window title; %@ is a file name")
            : String(localized: "\(items.count) Items Info", comment: "Get Info window title for several items")
        window.isReleasedWhenClosed = false
        // A small panel of facts, as Finder's: the green button zooms, it does not go full screen.
        window.collectionBehavior.insert(.fullScreenNone)
        let content = NSHostingView(rootView: InfoView(items: items).bambooTinted())
        window.contentView = content
        // As tall as what it shows (one file with Open With and permissions needs more than a
        // few items do), within the screen.
        let fitting = content.fittingSize.height
        if fitting > 0 {
            let room = (window.screen ?? NSScreen.main)?.visibleFrame.height ?? 800
            window.setContentSize(NSSize(width: 380, height: min(max(fitting, 300), room - 80)))
        }
        // Each new one a little lower and to the right, like Finder's stack of info windows.
        if let last = open.last {
            window.setFrameTopLeftPoint(NSPoint(x: last.frame.minX + 24, y: last.frame.maxY - 24))
        } else {
            window.center()
        }
        open.append(window)
        // The registration is removed with the window, so closed info windows leave nothing behind.
        let token = ObserverToken()
        token.value = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { note in
            let closed = (note.object as AnyObject?).map(ObjectIdentifier.init)
            MainActor.assumeIsolated { open.removeAll { ObjectIdentifier($0) == closed } }
            if let value = token.value { NotificationCenter.default.removeObserver(value) }
            token.value = nil
        }
        window.makeKeyAndOrderFront(nil)
        // The window would start with the cursor in "Permissions as number", its only text
        // field: ⌘Z after ticking a box then went to that field instead of undoing the change,
        // and the field kept the old number while the boxes changed.
        DispatchQueue.main.async { window.makeFirstResponder(nil) }
    }
}

private struct InfoView: View {
    let items: [FileItem]
    @State private var folderSize: FolderSize?
    @State private var lastOpened: Date?

    private var one: FileItem? { items.count == 1 ? items[0] : nil }
    private var isRemote: Bool { items.first?.url.isRemote ?? false }

    /// One line beside its label, shortened in the middle like the inspector and Finder's path;
    /// the whole path on hover. Wrapped, it fell under the label as a ragged right-aligned block,
    /// and a LabeledContent moves a long value under its label, so the row is laid out here.
    private func whereRow(_ path: String) -> some View {
        HStack(spacing: 12) {
            Text("Where").layoutPriority(1)
            Spacer(minLength: 0)
            Text((path as NSString).abbreviatingWithTildeInPath)
                .lineLimit(1).truncationMode(.middle)
                .foregroundStyle(.secondary)
                .help(path)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }

    var body: some View {
        Form {
            header
            Section("General") {
                if let one {
                    LabeledContent("Kind", value: one.kind)
                    LabeledContent("Size", value: sizeText)
                    whereRow(one.url.deletingLastPathComponent().displayPath)
                    if let d = one.created { LabeledContent("Created", value: Format.date.string(from: d)) }
                    if let d = one.modified { LabeledContent("Modified", value: Format.date.string(from: d)) }
                    if let d = one.added { LabeledContent("Added", value: Format.date.string(from: d)) }
                    if let d = lastOpened {
                        LabeledContent("Last opened", value: Format.date.string(from: d))
                    }
                    if !one.tags.isEmpty { LabeledContent("Tags", value: one.tags.joined(separator: ", ")) }
                } else {
                    LabeledContent("Items", value: "\(items.count)")
                    LabeledContent("Size", value: sizeText)
                    whereRow(commonFolder)
                }
            }
            if let one, !one.isDirectory, one.url.isFileURL {
                OpenWithSection(url: one.url)
            }
            if let one, !one.permissions.isEmpty {
                Section("Permissions") { PermissionsEditor(item: one, inForm: true) }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 340, minHeight: 300)
        .task { await measure() }
        .task {
            // Spotlight is asked once and off the main thread, not on every redraw (about five
            // a second while a folder is measured).
            guard let url = one?.url, url.isFileURL else { return }
            lastOpened = (try? await offMain { Spotlight.lastUsed(url.path) }) ?? nil
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(nsImage: one?.icon ?? NSWorkspace.shared.icon(for: .item))
                .resizable().frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 2) {
                Text(one?.name ?? String(localized: "\(items.count) items")).font(.headline).lineLimit(2).textSelection(.enabled)
                Text(sizeText).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Size

    private var sizeText: String {
        let fileBytes = items.filter { !$0.isDirectory }.compactMap(\.size).reduce(0, +)
        let hasFolders = items.contains(where: \.isDirectory)
        if !hasFolders { return Format.size.string(fromByteCount: fileBytes) + bytesSuffix(fileBytes) }
        if isRemote {
            let size = Format.size.string(fromByteCount: fileBytes)
            return items.count == 1 ? String(localized: "Folder on a server")
                : String(localized: "\(size) plus folders", comment: "%@ is a size such as 12 MB: the files' size, folders not counted")
        }
        guard let folderSize else { return String(localized: "Calculating…") }
        let total = fileBytes + folderSize.bytes
        let count = folderSize.files + items.filter { !$0.isDirectory }.count
        return Format.size.string(fromByteCount: total) + bytesSuffix(total) + " · " + String(localized: "\(count) files") + (folderSize.done ? "" : "…")
    }

    private func bytesSuffix(_ bytes: Int64) -> String {
        bytes >= 1000 ? " " + String(localized: "(\(bytes.formatted()) bytes)", comment: "Exact size; %@ is a number of bytes, always 1,000 or more") : ""
    }

    /// Counts what is inside the folders off the main thread, updating as it goes.
    private func measure() async {
        let folders = items.filter { $0.isDirectory && $0.url.isFileURL }.map(\.url)
        guard !folders.isEmpty else { return }
        folderSize = FolderSize()
        for await size in FolderSize.measure(folders) { folderSize = size }
    }

    private var commonFolder: String {
        let folders = Set(items.map { $0.url.deletingLastPathComponent().displayPath })
        return folders.count == 1 ? folders.first! : String(localized: "Several folders")
    }

}

/// The app a file opens in, and the choice to open every file of its type with it.
private struct OpenWithSection: View {
    let url: URL
    @State private var apps: [URL] = []
    @State private var chosen: URL?
    @State private var note: String?
    /// Read in `load`, not while drawing: both ask the system (LaunchServices, the file's type).
    @State private var type: UTType?
    @State private var defaultApp: URL?

    var body: some View {
        Section("Open With") {
            Picker("App", selection: $chosen) {
                ForEach(apps, id: \.self) { app in
                    Label {
                        let name = app.deletingPathExtension().lastPathComponent
                        Text(app == defaultApp ? String(localized: "\(name) (default)", comment: "%@ is the name of the app that opens this file by default") : name)
                    } icon: {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                    }
                    .tag(Optional(app))
                }
            }
            if let type, let chosen, chosen != defaultApp {
                Button("Use \(chosen.deletingPathExtension().lastPathComponent) for All \(type.localizedDescription ?? url.pathExtension) Files") {
                    Task {
                        do {
                            try await NSWorkspace.shared.setDefaultApplication(at: chosen, toOpen: type)
                            note = String(localized: "Done. Files of this type now open in \(chosen.deletingPathExtension().lastPathComponent).", comment: "%@ is an app name")
                            load()
                        } catch {
                            note = error.localizedDescription
                        }
                    }
                }
            }
            if let chosen, chosen != defaultApp {
                Button("Open with \(chosen.deletingPathExtension().lastPathComponent)") {
                    NSWorkspace.shared.open([url], withApplicationAt: chosen, configuration: NSWorkspace.OpenConfiguration())
                }
            }
            if let note { Text(note).font(.callout).foregroundStyle(.secondary) }
        }
        .onAppear(perform: load)
    }

    private func load() {
        type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
        let defaultApp = NSWorkspace.shared.urlForApplication(toOpen: url)
        self.defaultApp = defaultApp
        var list = NSWorkspace.shared.urlsForApplications(toOpen: url)
        if let d = defaultApp { list.removeAll { $0 == d }; list.insert(d, at: 0) }
        // The same app can be installed twice (for example in /Applications and in a build folder).
        var seen = Set<String>()
        apps = list.filter { seen.insert($0.lastPathComponent).inserted }
        chosen = defaultApp ?? apps.first
    }
}

/// Holds a block observer's token so the block can remove itself.
final class ObserverToken: @unchecked Sendable {
    var value: NSObjectProtocol?
}
