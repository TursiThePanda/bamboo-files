import AppKit
import SwiftUI

/// The details under the preview (⌥⌘P): general facts, permissions and what the file says about
/// itself (EXIF, codec, pages...). Each section folds; which ones are folded is remembered.
struct InspectorView: View {
    let item: FileItem
    let reload: () -> Void
    /// The folder that is open, with nothing selected: its size is counted on a click only. Every
    /// step into a folder used to start a count, also at the root of a disk or a NAS (#42).
    var isOpenFolder = false
    @State private var details: DetailGroup?
    @State private var flags = Flags()
    /// The item `flags` were read from.
    @State private var flagsFor: URL?
    @State private var error: String?
    @State private var folderSize: FolderSize?
    /// The open folder whose size was asked for with the button.
    @State private var counting: URL?
    @State private var lastOpened: Date?
    @State private var origin: DownloadOrigin?
    /// The file `details` and `lastOpened` are for.
    @State private var detailsFor: URL?
    @StateObject private var refresh = UndoRefresh()
    @AppStorage("inspectorFolded") private var folded = ""

    private struct Flags: Equatable { var hidden = false; var extensionHidden = false }

    /// What the details are read again for: another file, a changed file, or an Undo of a flag.
    /// Not the whole item: a file that is being written changes its size on every folder refresh.
    private struct DetailsKey: Equatable { let url: URL; let modified: Date?; let revision: Int }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.headline).lineLimit(3).textSelection(.enabled)
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
            section("General", key: "general") { general }
            if item.url.isFileURL, !item.isDirectory {
                section("Open With", key: "openwith") { OpenWithControls(url: item.url) }
            }
            if !item.permissions.isEmpty {
                section("Permissions", key: "permissions") { PermissionsEditor(item: item, onChange: reload) }
            }
            if let details {
                section(verbatim: details.title, key: "details") {
                    ForEach(details.rows, id: \.self) { row in
                        if let link = row.link {
                            line(row.label) { Link(row.value, destination: link) }
                        } else {
                            line(row.label) { Text(row.value).textSelection(.enabled) }
                        }
                    }
                }
            }
            if item.url.isFileURL, !item.isDirectory {
                section("Checksum", key: "checksum") { ChecksumView(url: item.url, modified: item.modified, size: item.size) }
            }
            if item.url.isFileURL {
                section("Time Machine", key: "timemachine") { TimeMachineView(url: item.url, reload: reload) }
            }
            if let error { Text(error).font(.callout).foregroundStyle(.red) }
        }
        .padding(12)
        // Room under the last section, so its last control does not sit on the status line.
        .padding(.bottom, 12)
        .onChange(of: error) { _, text in if let text { AccessibilityNotification.Announcement(text).post() } }
        .task(id: DetailsKey(url: item.url, modified: item.modified, revision: refresh.revision)) {
            error = nil
            // The same file changed: its details stay until the new ones are read, so the section
            // does not go away and come back on every refresh.
            if detailsFor != item.url {
                details = nil
                lastOpened = nil
                origin = nil
                detailsFor = item.url
            }
            // Off the main thread: a disk that sleeps would hold the window (#35).
            let item = item
            let read = try? await VolumeGate.shared.run(on: item.url) { Self.readFlags(item.url) }
            guard !Task.isCancelled else { return }
            flags = read ?? Flags()
            flagsFor = item.url
            let url = item.url, isPackage = item.isPackage
            // Spotlight can take a moment; it is asked off the main thread, not while drawing.
            let opened = url.isFileURL ? (try? await offMain { Spotlight.lastUsed(url.path) }) ?? nil : nil
            guard !Task.isCancelled else { return }
            lastOpened = opened
            let found = try? await offMain { DownloadOrigin.read(url) }
            // A slow read for the file selected before must not show its origin for this one.
            guard !Task.isCancelled else { return }
            origin = found
            let loaded = await FileDetails.loadOffMain(url, isPackage: isPackage)
            // A slow file selected before must not show its details for this one.
            guard !Task.isCancelled else { return }
            details = loaded
        }
        // Keyed by the file only: a refresh of the same folder must not start the count again.
        .task(id: item.url) {
            folderSize = nil
            counting = nil
            guard measuresFolder, !isOpenFolder else { return }
            await measure()
        }
        .task(id: counting) { if counting == item.url { await measure() } }
    }

    private func measure() async {
        folderSize = FolderSize()
        for await size in FolderSize.measure([item.url]) { folderSize = size }
    }

    private var subtitle: String {
        if let size = item.size { return "\(item.kind) · \(Format.size.string(fromByteCount: size))" }
        if let f = folderSize, f.done { return "\(item.kind) · \(Format.size.string(fromByteCount: f.bytes))" }
        return item.kind
    }

    /// Local folders and packages are measured by walking them; a server folder is not.
    private var measuresFolder: Bool { item.isDirectory && item.url.isFileURL && item.size == nil }

    private func sizeText(_ bytes: Int64) -> String {
        bytes >= 1000 ? "\(Format.size.string(fromByteCount: bytes)) (\(bytes.formatted()) B)" : Format.size.string(fromByteCount: bytes)
    }

    @ViewBuilder private var folderLines: some View {
        if folderSize == nil, measuresFolder, isOpenFolder {
            line(String(localized: "Size")) {
                Button("Calculate") { counting = item.url }.controlSize(.small)
            }
        }
        if let f = folderSize {
            let more = f.done ? "" : "…"
            if f.files + f.folders == 0 && !f.done {
                // Nothing counted yet: zeros would look like an empty folder.
                line(String(localized: "Size")) { Text(String(localized: "Calculating…")) }
            } else {
                line(String(localized: "Size")) { Text(sizeText(f.bytes) + more) }
                line(String(localized: "On disk")) { Text(sizeText(f.allocated) + more) }
                line(String(localized: "Contains")) {
                    Text(String(localized: "\(f.files) files") + ", " + String(localized: "\(f.folders) folders") + more)
                }
            }
        }
    }

    // MARK: General

    @ViewBuilder private var general: some View {
        line(String(localized: "Where")) {
            // One line, shortened in the middle like Finder's path; the whole path on hover.
            let path = (item.url.deletingLastPathComponent().displayPath as NSString).abbreviatingWithTildeInPath
            Text(path)
                .lineLimit(1).truncationMode(.middle)
                .help(path)
                .textSelection(.enabled)
        }
        if let size = item.size {
            line(String(localized: "Size")) { Text(sizeText(size)) }
        }
        folderLines
        if let d = item.modified { line(String(localized: "Modified")) { Text(Format.date.string(from: d)) } }
        if let d = item.created { line(String(localized: "Created")) { Text(Format.date.string(from: d)) } }
        if let d = item.added { line(String(localized: "Added")) { Text(Format.date.string(from: d)) } }
        if let d = lastOpened {
            line(String(localized: "Last opened")) { Text(Format.date.string(from: d)) }
        }
        if let origin { originLine(origin) }
        if !item.tags.isEmpty { line(String(localized: "Tags")) { Text(item.tags.joined(separator: ", ")) } }
        if !item.isDirectory || item.isPackage, !item.url.pathExtension.isEmpty {
            line(String(localized: "Extension")) { Text(item.url.pathExtension) }
        }
        if item.url.isFileURL {
            if !item.url.pathExtension.isEmpty {
                line(String(localized: "Hide extension")) {
                    Toggle(String(localized: "Hide extension"), isOn: Binding(get: { flags.extensionHidden }, set: { setFlag(\.extensionHidden, $0) }))
                        .labelsHidden().toggleStyle(.checkbox)
                }
            }
            line(String(localized: "Hidden")) {
                Toggle(String(localized: "Hidden"), isOn: Binding(get: { flags.hidden }, set: { setFlag(\.hidden, $0) }))
                    .labelsHidden().toggleStyle(.checkbox)
                    // A dot file is hidden by its name; the flag cannot show it.
                    .disabled(item.name.hasPrefix("."))
            }
        }
    }

    /// "Where from", as in Finder: the addresses, then the app and time of the download. Read only.
    private func originLine(_ origin: DownloadOrigin) -> some View {
        line(String(localized: "Where From")) {
            VStack(alignment: .trailing, spacing: 2) {
                ForEach(origin.sources, id: \.self) { address in
                    Text(address).lineLimit(1).truncationMode(.middle).help(address).textSelection(.enabled)
                }
                if origin.app != nil || origin.date != nil {
                    let by = origin.app.map { String(localized: "by \($0)", comment: "Where From: the app that downloaded the file; %@ is its name") }
                    let when = origin.date.map { Format.date.string(from: $0) }
                    Text([by, when].compactMap { $0 }.joined(separator: ", ")).foregroundStyle(.secondary)
                }
            }
        }
    }

    private nonisolated static func readFlags(_ url: URL) -> Flags {
        guard url.isFileURL else { return Flags() }
        // A new URL: resource values are cached per URL, and after Undo they must be read again.
        let v = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.isHiddenKey, .hasHiddenExtensionKey])
        return Flags(hidden: v?.isHidden ?? false, extensionHidden: v?.hasHiddenExtension ?? false)
    }

    private func setFlag(_ key: WritableKeyPath<Flags, Bool>, _ on: Bool) {
        // Still those of the file selected before.
        guard flagsFor == item.url else { return }
        let hidden = key == \Flags.hidden
        let url = item.url, reload = reload, refresh = refresh
        let write: @MainActor (Bool) -> Bool = { value in
            var values = URLResourceValues()
            if hidden { values.isHidden = value } else { values.hasHiddenExtension = value }
            var target = url
            return (try? target.setResourceValues(values)) != nil
        }
        var values = URLResourceValues()
        if hidden { values.isHidden = on } else { values.hasHiddenExtension = on }
        var target = url
        do {
            try target.setResourceValues(values)
            flags[keyPath: key] = on
            error = nil
            reload()
            FileUndo.changed(url, action: hidden ? String(localized: "Hidden", comment: "Undo action name (Edit > Undo Hidden)")
                                            : String(localized: "Hide Extension", comment: "Undo action name (Edit > Undo Hide Extension)"),
                             // The item does not carry these flags, so a reload alone would leave
                             // the checkbox as it was before Undo.
                             back: { defer { reload(); refresh.revision += 1 }; return write(!on) },
                             forth: { defer { reload(); refresh.revision += 1 }; return write(on) })
        } catch {
            self.error = error.localizedDescription
        }
    }

    // MARK: Layout

    private func section<Content: View>(_ title: LocalizedStringKey, key: String, @ViewBuilder content: () -> Content) -> some View {
        section(Text(title), key: key, content: content)
    }

    /// A title that is already translated (from FileDetails). Labelled, because an unlabelled
    /// String overload wins over LocalizedStringKey for literals and drops their translation.
    private func section<Content: View>(verbatim title: String, key: String, @ViewBuilder content: () -> Content) -> some View {
        section(Text(verbatim: title), key: key, content: content)
    }

    private func section<Content: View>(_ title: Text, key: String, @ViewBuilder content: () -> Content) -> some View {
        let open = Binding(get: { !folded.split(separator: ",").contains(Substring(key)) },
                           set: { show in
                               var keys = Set(folded.split(separator: ",").map(String.init))
                               if show { keys.remove(key) } else { keys.insert(key) }
                               folded = keys.sorted().joined(separator: ",")
                           })
        let rows = content()
        return DisclosureGroup(isExpanded: open) {
            VStack(alignment: .leading, spacing: 0) { rows }.padding(.top, 4)
        } label: {
            title.font(.subheadline.weight(.semibold))
        }
    }

    private func line<Value: View>(_ label: String, @ViewBuilder value: () -> Value) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(label).foregroundStyle(.secondary).fixedSize()
                Spacer(minLength: 8)
                value()
            }
            .font(.callout)
            .padding(.vertical, 5)
            Divider()
        }
    }
}

/// Several items selected: how many, how much room they take (folders counted, as the old Get
/// Info did) and the folder they are in.
struct MultiSelectionInfo: View {
    let items: [FileItem]
    @State private var folderSize: FolderSize?

    private var folders: [URL] { items.filter { $0.isDirectory && $0.url.isFileURL }.map(\.url) }

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "square.on.square").font(.system(size: 40, weight: .light))
                .foregroundStyle(.secondary).padding(.bottom, 8)
                .accessibilityHidden(true)
            Text("\(items.count) items").font(.headline)
            if let size = sizeText { Text(size).foregroundStyle(.secondary) }
            let path = (commonFolder as NSString).abbreviatingWithTildeInPath
            Text(path).font(.callout).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle).help(path).textSelection(.enabled)
                .padding(.horizontal, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Keyed by the files, so a refresh of the same folder does not start the count again.
        .task(id: items.map(\.url)) {
            folderSize = nil
            guard !folders.isEmpty else { return }
            folderSize = FolderSize()
            for await size in FolderSize.measure(folders) { folderSize = size }
        }
    }

    private var sizeText: String? {
        let bytes = items.filter { !$0.isDirectory }.compactMap(\.size).reduce(0, +)
        if let folderSize {
            let more = folderSize.done ? "" : "…"
            return Format.size.string(fromByteCount: bytes + folderSize.bytes) + more
        }
        if !folders.isEmpty { return String(localized: "Calculating…") }
        return bytes > 0 ? Format.size.string(fromByteCount: bytes) : nil
    }

    private var commonFolder: String {
        let places = Set(items.map { $0.url.deletingLastPathComponent().displayPath })
        return places.count == 1 ? places.first! : String(localized: "Several folders")
    }
}

/// Counts the Undo and Redo steps that changed a file behind a view's back. The undo closures
/// outlive the view's body, so they bump this, and the view reads its state from disk again.
@MainActor
final class UndoRefresh: ObservableObject {
    @Published var revision = 0
}

/// Read, write and execute for owner, group and everyone, the same as a number (644), the group
/// and the lock. Used in the inspector and in Get Info.
struct PermissionsEditor: View {
    let item: FileItem
    var onChange: () -> Void = {}
    /// In Get Info's form: labels as large and dark as the form's own, values grey.
    var inForm = false
    @State private var mode: UInt32 = 0
    @State private var octal = ""
    @State private var group = ""
    @State private var locked = false
    /// The item that the four above were read from. Until then a click changes nothing.
    @State private var stateFor: URL?
    @State private var error: String?
    /// The undo manager of the window this editor sits in: Get Info's own window keeps its own
    /// steps, and Edit > Undo in the browser does not undo a change made in Get Info.
    @Environment(\.undoManager) private var undoManager
    @StateObject private var refresh = UndoRefresh()

    private struct StateKey: Equatable { let item: FileItem; let revision: Int }

    private var labelStyle: HierarchicalShapeStyle { inForm ? .primary : .secondary }
    private var valueStyle: HierarchicalShapeStyle { inForm ? .secondary : .primary }
    private var rowFont: Font { inForm ? .body : .callout }

    private var isLocal: Bool { item.url.isFileURL }
    /// Every row below the grid as tall as the one with the group picker, so the gaps are even.
    private static let rowHeight: CGFloat = 24

    var body: some View {
        // Rows of the grid and rows below it about the same distance apart (24 + 2, 18 + 8).
        VStack(alignment: .leading, spacing: 2) {
            // Every label on one line: wrapped, the German words were hyphenated over two lines
            // ("Schrei-ben", "Eigen-tümer"). The first layout that fits the pane's width is used.
            ViewThatFits(in: .horizontal) {
                grid(spacing: 16, titleFont: rowFont)
                grid(spacing: 8, titleFont: rowFont)
                grid(spacing: 4, titleFont: .caption)
            }
            .padding(.vertical, 4)
            HStack {
                Text("As number").foregroundStyle(labelStyle)
                Spacer()
                Text(Permissions.string(mode_t(mode) | (item.isDirectory ? S_IFDIR : 0)))
                    .font(rowFont.monospaced()).foregroundStyle(.secondary)
                TextField("", text: $octal)
                    .font(rowFont.monospaced())
                    .frame(width: 48)
                    // Ends at the right edge like every other value.
                    .multilineTextAlignment(.trailing)
                    .onSubmit(applyOctal)
                    .accessibilityLabel(Text("Permissions as number"))
            }
            .font(rowFont)
            .frame(minHeight: Self.rowHeight)
            HStack {
                Text("Owner").foregroundStyle(labelStyle)
                Spacer()
                // Changing the owner needs an administrator; Bamboo does not ask for one.
                Text(item.owner).foregroundStyle(valueStyle).textSelection(.enabled)
            }
            .font(rowFont)
            .frame(minHeight: Self.rowHeight)
            HStack {
                Text("Group").foregroundStyle(labelStyle)
                Spacer()
                if isLocal {
                    // A menu with its own label rather than a pop-up button: the pop-up keeps a
                    // margin round its arrows and stood short of the right edge every other value
                    // ends at (David, 2026-12-06). The current group is ticked in the menu.
                    Menu {
                        Picker(String(localized: "Group"), selection: Binding(get: { group }, set: { setGroup($0) })) {
                            ForEach(groups, id: \.self) { Text($0).tag($0) }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    } label: {
                        HStack(spacing: 4) {
                            Text(group)
                            Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(.tint)
                        .contentShape(Rectangle())
                        // The menu button is the one element VoiceOver stops at ("Group, staff");
                        // its text and arrows were a second one.
                        .accessibilityHidden(true)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel(Text("Group"))
                    .accessibilityValue(Text(group))
                } else {
                    Text(item.group).foregroundStyle(valueStyle)
                }
            }
            .font(rowFont)
            .frame(minHeight: Self.rowHeight)
            if isLocal {
                HStack {
                    Text("Locked").foregroundStyle(labelStyle)
                    Spacer()
                    Toggle(String(localized: "Locked"), isOn: Binding(get: { locked }, set: { setLocked($0) })).labelsHidden().toggleStyle(.checkbox)
                }
                .font(rowFont)
                .frame(minHeight: Self.rowHeight)
            }
            if let error { Text(error).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
        }
        // Also after Undo and Redo: in Get Info the item never changes, and the lock is not part
        // of the item, so the boxes would keep the undone state and the next click write it back.
        .task(id: StateKey(item: item, revision: refresh.revision)) {
            // First what the listing knows, then what the disk says now, off the main thread (#35).
            if stateFor != item.url {
                mode = Self.bits(item.permissions)
                octal = String(mode, radix: 8)
                group = item.group
                locked = false
            }
            error = nil
            let item = item
            let now = isLocal ? (try? await VolumeGate.shared.run(on: item.url) { Self.onDisk(item.url) }) ?? nil : nil
            guard !Task.isCancelled else { return }
            if let now {
                mode = now.mode
                octal = String(mode, radix: 8)
                group = getgrgid(now.group).map { String(cString: $0.pointee.gr_name) } ?? item.group
                locked = now.locked
            } else {
                mode = Self.bits(item.permissions)
                octal = String(mode, radix: 8)
                group = item.group
            }
            stateFor = item.url
        }
    }

    private func grid(spacing: CGFloat, titleFont: Font) -> some View {
        Grid(alignment: .leading, horizontalSpacing: spacing, verticalSpacing: 8) {
            GridRow {
                Text("")
                Text("Read").font(.caption).foregroundStyle(.secondary).fixedSize().gridColumnAlignment(.center)
                Text("Write").font(.caption).foregroundStyle(.secondary).fixedSize().gridColumnAlignment(.center)
                Text("Execute").font(.caption).foregroundStyle(.secondary).fixedSize().gridColumnAlignment(.center)
            }
            ForEach(Array([String(localized: "Owner"), String(localized: "Group"), String(localized: "Everyone")].enumerated()), id: \.offset) { row, title in
                GridRow {
                    // The same look as the labels of the rows below.
                    Text(title).font(titleFont).foregroundStyle(labelStyle).fixedSize()
                    ForEach(0..<3, id: \.self) { col in
                        let bit = UInt32(1) << UInt32(8 - (row * 3 + col))
                        let what = [String(localized: "Read"), String(localized: "Write"), String(localized: "Execute")][col]
                        // VoiceOver: "Owner: Read". Set outright as well: with the hidden label alone
                        // the boxes were found without a name (review 2026-12-06).
                        Toggle("\(title): \(what)", isOn: Binding(get: { mode & bit != 0 }, set: { on in setMode(on ? mode | bit : mode & ~bit) }))
                            .labelsHidden()
                            .toggleStyle(.checkbox)
                            .accessibilityLabel(Text(verbatim: "\(title): \(what)"))
                    }
                }
            }
        }
    }

    /// The file's group first, then every group the user is in (the only ones a file may move to).
    private var groups: [String] {
        var list = [item.group]
        for name in Self.userGroups where !list.contains(name) { list.append(name) }
        return list
    }

    private static let userGroups: [String] = {
        let user = getpwuid(getuid())
        guard let user else { return [] }
        var count: Int32 = 64
        var ids = [Int32](repeating: 0, count: Int(count))
        guard getgrouplist(user.pointee.pw_name, Int32(bitPattern: user.pointee.pw_gid), &ids, &count) != -1 else { return [] }
        let names = ids.prefix(Int(count)).compactMap { id -> String? in
            guard let g = getgrgid(gid_t(bitPattern: id)) else { return nil }
            return String(cString: g.pointee.gr_name)
        }
        // Keep the order, drop repeats and system groups whose names start with "_".
        var seen = Set<String>()
        return names.filter { !$0.hasPrefix("_") && seen.insert($0).inserted }
    }()

    /// "drwsr-x--T" -> 0o5750: setuid, setgid and sticky included, so a change of one box does
    /// not clear them.
    static func bits(_ symbolic: String) -> UInt32 {
        let chars = Array(symbolic.dropFirst())
        guard chars.count == 9 else { return 0 }
        var mode: UInt32 = 0
        for (i, c) in chars.enumerated() where c != "-" && c != "S" && c != "T" { mode |= UInt32(1) << UInt32(8 - i) }
        if "sS".contains(chars[2]) { mode |= UInt32(S_ISUID) }
        if "sS".contains(chars[5]) { mode |= UInt32(S_ISGID) }
        if "tT".contains(chars[8]) { mode |= UInt32(S_ISVTX) }
        return mode
    }

    /// An item on this Mac as it is on the disk now (a link itself, not what it points to).
    private nonisolated static func onDisk(_ url: URL) -> (mode: UInt32, group: gid_t, locked: Bool)? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        return (UInt32(info.st_mode) & 0o7777, info.st_gid, info.st_flags & UInt32(UF_IMMUTABLE) != 0)
    }

    private func applyOctal() {
        guard (3...4).contains(octal.count), let value = UInt32(octal, radix: 8), value <= 0o7777 else {
            octal = String(mode, radix: 8)
            error = String(localized: "Type three or four digits from 0 to 7, for example 644.")
            return
        }
        setMode(value, typed: true)
    }

    /// chmod on the item itself: a link's own mode is changed, never the file it points to.
    private static func write(_ mode: UInt32, to url: URL) -> Bool {
        lchmod(url.path, mode_t(mode)) == 0
    }

    private func setMode(_ new: UInt32, typed: Bool = false) {
        let old = mode
        guard new != old, stateFor == item.url else { return }
        // A field that is being edited does not take a new text, so the number stayed the old
        // one when a box was ticked with the cursor in it.
        if !typed, let window = NSApp.keyWindow, window.firstResponder is NSTextView { window.makeFirstResponder(nil) }
        mode = new
        octal = String(new, radix: 8)
        error = nil
        if isLocal {
            let url = item.url, onChange = onChange, refresh = refresh
            if Self.write(new, to: url) {
                onChange()
                FileUndo.changed(url, action: String(localized: "Permissions", comment: "Undo action name (Edit > Undo Permissions)"), in: undoManager,
                                 back: { defer { onChange(); refresh.revision += 1 }; return Self.write(old, to: url) },
                                 forth: { defer { onChange(); refresh.revision += 1 }; return Self.write(new, to: url) })
            } else {
                let code = errno
                mode = old
                octal = String(old, radix: 8)
                error = String(cString: strerror(code))
            }
            return
        }
        let url = item.url
        Task { @MainActor in
            do {
                try await offMainBlocking { try RemoteSessions.client(for: url).setPermissions(url.path, new) }
                RemoteFiles.changed(url.deletingLastPathComponent().normalized)
            } catch {
                mode = old; octal = String(old, radix: 8); self.error = error.localizedDescription
            }
        }
    }

    /// chgrp on the item itself, not through a link. Returns 0 or the errno of the failure, read
    /// right where it happened (a later call may overwrite errno).
    private static func chgrp(_ name: String, _ url: URL) -> Int32 {
        // -1: no such group (getgrnam sets no errno worth showing for that).
        guard let g = getgrnam(name) else { return -1 }
        return lchown(url.path, uid_t.max, g.pointee.gr_gid) == 0 ? 0 : errno
    }

    private static func write(group name: String, to url: URL) -> Bool { chgrp(name, url) == 0 }

    private func setGroup(_ name: String) {
        let old = group
        guard name != old, stateFor == item.url else { return }
        let url = item.url, onChange = onChange, refresh = refresh
        let code = Self.chgrp(name, url)
        if code == 0 {
            group = name
            error = nil
            onChange()
            FileUndo.changed(url, action: String(localized: "Group", comment: "Undo action name (Edit > Undo Group)"), in: undoManager,
                             back: { defer { onChange(); refresh.revision += 1 }; return Self.write(group: old, to: url) },
                             forth: { defer { onChange(); refresh.revision += 1 }; return Self.write(group: name, to: url) })
        } else {
            error = code == -1 ? String(localized: "There is no group “\(name)” on this Mac.")
                              : String(cString: strerror(code))
        }
    }

    private static func write(locked: Bool, to url: URL) -> Bool {
        var values = URLResourceValues()
        values.isUserImmutable = locked
        var target = url
        return (try? target.setResourceValues(values)) != nil
    }

    private func setLocked(_ on: Bool) {
        guard stateFor == item.url else { return }
        let url = item.url, onChange = onChange, refresh = refresh
        var values = URLResourceValues()
        values.isUserImmutable = on
        var target = url
        do {
            try target.setResourceValues(values)
            locked = on
            error = nil
            onChange()
            FileUndo.changed(url, action: String(localized: "Locked", comment: "Undo action name (Edit > Undo Locked)"), in: undoManager,
                             back: { defer { onChange(); refresh.revision += 1 }; return Self.write(locked: !on, to: url) },
                             forth: { defer { onChange(); refresh.revision += 1 }; return Self.write(locked: on, to: url) })
        } catch {
            self.error = error.localizedDescription
        }
    }
}
