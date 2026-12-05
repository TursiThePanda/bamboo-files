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
        window.contentView = NSHostingView(rootView: InfoView(items: items).bambooTinted())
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
    }
}

private struct InfoView: View {
    let items: [FileItem]
    @State private var folderSize: FolderSize?
    @State private var mode: UInt32 = 0
    @State private var modeError: String?

    private var one: FileItem? { items.count == 1 ? items[0] : nil }
    private var isRemote: Bool { items.first?.url.isRemote ?? false }

    var body: some View {
        Form {
            header
            Section("General") {
                if let one {
                    LabeledContent("Kind", value: one.kind)
                    LabeledContent("Size", value: sizeText)
                    LabeledContent("Where") {
                        Text(one.url.deletingLastPathComponent().displayPath)
                            .textSelection(.enabled).lineLimit(3).multilineTextAlignment(.trailing)
                    }
                    if let d = one.created { LabeledContent("Created", value: Format.date.string(from: d)) }
                    if let d = one.modified { LabeledContent("Modified", value: Format.date.string(from: d)) }
                    if let d = one.added { LabeledContent("Added", value: Format.date.string(from: d)) }
                    if one.url.isFileURL, let d = Spotlight.lastUsed(one.url.path) {
                        LabeledContent("Last opened", value: Format.date.string(from: d))
                    }
                    if !one.tags.isEmpty { LabeledContent("Tags", value: one.tags.joined(separator: ", ")) }
                } else {
                    LabeledContent("Items", value: "\(items.count)")
                    LabeledContent("Size", value: sizeText)
                    LabeledContent("Where") {
                        Text(commonFolder).textSelection(.enabled).lineLimit(3).multilineTextAlignment(.trailing)
                    }
                }
            }
            if let one, !one.isDirectory, one.url.isFileURL {
                OpenWithSection(url: one.url)
            }
            if let one, !one.permissions.isEmpty {
                permissions(one)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 340, minHeight: 300)
        .task { await measure() }
        .onAppear { if let one { mode = Self.bits(one.permissions) } }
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

    private struct FolderSize { var bytes: Int64; var files: Int; var done: Bool }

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
        folderSize = FolderSize(bytes: 0, files: 0, done: false)
        let stream = AsyncStream<FolderSize> { continuation in
            let task = Task.detached(priority: .utility) {
                var size = FolderSize(bytes: 0, files: 0, done: false)
                var lastReport = Date()
                for folder in folders {
                    let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
                    while let url = walker?.nextObject() as? URL {
                        if Task.isCancelled { continuation.finish(); return }
                        let v = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                        guard v?.isRegularFile == true else { continue }
                        size.bytes += Int64(v?.fileSize ?? 0)
                        size.files += 1
                        if Date().timeIntervalSince(lastReport) > 0.2 { continuation.yield(size); lastReport = Date() }
                    }
                }
                size.done = true
                continuation.yield(size)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        for await size in stream { folderSize = size }
    }

    private var commonFolder: String {
        let folders = Set(items.map { $0.url.deletingLastPathComponent().displayPath })
        return folders.count == 1 ? folders.first! : String(localized: "Several folders")
    }

    // MARK: Permissions

    private func permissions(_ item: FileItem) -> some View {
        Section {
            LabeledContent("Owner", value: item.owner)
            LabeledContent("Group", value: item.group)
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                GridRow {
                    Text("")
                    Text("Read").font(.caption).foregroundStyle(.secondary).gridColumnAlignment(.center)
                    Text("Write").font(.caption).foregroundStyle(.secondary).gridColumnAlignment(.center)
                    Text("Execute").font(.caption).foregroundStyle(.secondary).gridColumnAlignment(.center)
                }
                ForEach(Array([String(localized: "Owner"), String(localized: "Group"), String(localized: "Everyone")].enumerated()), id: \.offset) { row, title in
                    GridRow {
                        Text(title)
                        ForEach(0..<3, id: \.self) { col in
                            let bit = UInt32(1) << UInt32(8 - (row * 3 + col))
                            Toggle("", isOn: Binding(get: { mode & bit != 0 }, set: { on in setMode(on ? mode | bit : mode & ~bit, item) }))
                                .labelsHidden()
                                .toggleStyle(.checkbox)
                        }
                    }
                }
            }
            LabeledContent("As text", value: "\(Permissions.string(mode_t(mode) | (item.isDirectory ? S_IFDIR : 0)))  \(String(mode, radix: 8))")
                .font(.callout.monospaced())
            if let modeError { Text(modeError).font(.callout).foregroundStyle(.red) }
        } header: {
            Text("Permissions")
        }
    }

    /// "drwxr-x---" -> 0o750
    static func bits(_ symbolic: String) -> UInt32 {
        let chars = Array(symbolic.dropFirst())
        guard chars.count == 9 else { return 0 }
        var mode: UInt32 = 0
        for (i, c) in chars.enumerated() where c != "-" { mode |= UInt32(1) << UInt32(8 - i) }
        return mode
    }

    private func setMode(_ new: UInt32, _ item: FileItem) {
        let old = mode
        mode = new
        modeError = nil
        if item.url.isFileURL {
            do {
                try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: new)], ofItemAtPath: item.url.path)
            } catch {
                mode = old
                modeError = error.localizedDescription
            }
            return
        }
        let url = item.url
        Task.detached {
            do {
                try RemoteSessions.client(for: url).setPermissions(url.path, new)
                await MainActor.run { RemoteFiles.changed(url.deletingLastPathComponent().normalized) }
            } catch {
                await MainActor.run { mode = old; modeError = error.localizedDescription }
            }
        }
    }
}

/// The app a file opens in, and the choice to open every file of its type with it.
private struct OpenWithSection: View {
    let url: URL
    @State private var apps: [URL] = []
    @State private var chosen: URL?
    @State private var note: String?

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

    private var type: UTType? { (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType }
    private var defaultApp: URL? { NSWorkspace.shared.urlForApplication(toOpen: url) }

    private func load() {
        var list = NSWorkspace.shared.urlsForApplications(toOpen: url)
        if let d = defaultApp { list.removeAll { $0 == d }; list.insert(d, at: 0) }
        // The same app can be installed twice (for example in /Applications and in a build folder).
        var seen = Set<String>()
        apps = list.filter { seen.insert($0.lastPathComponent).inserted }
        chosen = defaultApp ?? apps.first
    }
}

/// Holds a block observer's token so the block can remove itself.
private final class ObserverToken: @unchecked Sendable {
    var value: NSObjectProtocol?
}
