import AppKit
import SwiftUI

/// The details under the preview (⌥⌘P): general facts, permissions and what the file says about
/// itself (EXIF, codec, pages...). Each section folds; which ones are folded is remembered.
struct InspectorView: View {
    let item: FileItem
    let reload: () -> Void
    @State private var details: DetailGroup?
    @State private var flags = Flags()
    @State private var error: String?
    @State private var folderSize: FolderSize?
    @AppStorage("inspectorFolded") private var folded = ""

    private struct Flags: Equatable { var hidden = false; var extensionHidden = false }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.headline).lineLimit(3).textSelection(.enabled)
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
            section("General", key: "general") { general }
            if !item.permissions.isEmpty {
                section("Permissions", key: "permissions") { PermissionsEditor(item: item, onChange: reload) }
            }
            if let details {
                section(LocalizedStringKey(details.title), key: "details") {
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
                section("Checksum", key: "checksum") { ChecksumView(url: item.url) }
            }
            if item.url.isFileURL {
                section("Time Machine", key: "timemachine") { TimeMachineView(url: item.url, reload: reload) }
            }
            if let error { Text(error).font(.callout).foregroundStyle(.red) }
        }
        .padding(12)
        .task(id: item) {
            error = nil
            details = nil
            flags = readFlags()
            let url = item.url, isPackage = item.isPackage
            details = await Task.detached(priority: .userInitiated) { await FileDetails.load(url, isPackage: isPackage) }.value
        }
        .task(id: item) {
            folderSize = nil
            guard measuresFolder else { return }
            folderSize = FolderSize()
            for await size in FolderSize.measure([item.url]) { folderSize = size }
        }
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
        if item.url.isFileURL, let d = Spotlight.lastUsed(item.url.path) {
            line(String(localized: "Last opened")) { Text(Format.date.string(from: d)) }
        }
        if !item.tags.isEmpty { line(String(localized: "Tags")) { Text(item.tags.joined(separator: ", ")) } }
        if !item.isDirectory || item.isPackage, !item.url.pathExtension.isEmpty {
            line(String(localized: "Extension")) { Text(item.url.pathExtension) }
        }
        if item.url.isFileURL {
            if !item.url.pathExtension.isEmpty {
                line(String(localized: "Hide extension")) {
                    Toggle("", isOn: Binding(get: { flags.extensionHidden }, set: { setFlag(\.extensionHidden, $0) }))
                        .labelsHidden().toggleStyle(.checkbox)
                }
            }
            line(String(localized: "Hidden")) {
                Toggle("", isOn: Binding(get: { flags.hidden }, set: { setFlag(\.hidden, $0) }))
                    .labelsHidden().toggleStyle(.checkbox)
                    // A dot file is hidden by its name; the flag cannot show it.
                    .disabled(item.name.hasPrefix("."))
            }
        }
    }

    private func readFlags() -> Flags {
        guard item.url.isFileURL else { return Flags() }
        let v = try? item.url.resourceValues(forKeys: [.isHiddenKey, .hasHiddenExtensionKey])
        return Flags(hidden: v?.isHidden ?? false, extensionHidden: v?.hasHiddenExtension ?? false)
    }

    private func setFlag(_ key: WritableKeyPath<Flags, Bool>, _ on: Bool) {
        var values = URLResourceValues()
        if key == \Flags.hidden { values.isHidden = on } else { values.hasHiddenExtension = on }
        var url = item.url
        do {
            try url.setResourceValues(values)
            flags[keyPath: key] = on
            error = nil
            reload()
        } catch {
            self.error = error.localizedDescription
        }
    }

    // MARK: Layout

    private func section<Content: View>(_ title: LocalizedStringKey, key: String, @ViewBuilder content: () -> Content) -> some View {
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
            Text(title).font(.subheadline.weight(.semibold))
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

/// Read, write and execute for owner, group and everyone, the same as a number (644), the group
/// and the lock. Used in the inspector and in Get Info.
struct PermissionsEditor: View {
    let item: FileItem
    var onChange: () -> Void = {}
    @State private var mode: UInt32 = 0
    @State private var octal = ""
    @State private var group = ""
    @State private var locked = false
    @State private var error: String?

    private var isLocal: Bool { item.url.isFileURL }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                GridRow {
                    Text("")
                    Text("Read").font(.caption).foregroundStyle(.secondary).gridColumnAlignment(.center)
                    Text("Write").font(.caption).foregroundStyle(.secondary).gridColumnAlignment(.center)
                    Text("Execute").font(.caption).foregroundStyle(.secondary).gridColumnAlignment(.center)
                }
                ForEach(Array([String(localized: "Owner"), String(localized: "Group"), String(localized: "Everyone")].enumerated()), id: \.offset) { row, title in
                    GridRow {
                        Text(title).font(.callout)
                        ForEach(0..<3, id: \.self) { col in
                            let bit = UInt32(1) << UInt32(8 - (row * 3 + col))
                            Toggle("", isOn: Binding(get: { mode & bit != 0 }, set: { on in setMode(on ? mode | bit : mode & ~bit) }))
                                .labelsHidden()
                                .toggleStyle(.checkbox)
                        }
                    }
                }
            }
            .padding(.vertical, 4)
            HStack {
                Text("As number").foregroundStyle(.secondary)
                Spacer()
                Text(Permissions.string(mode_t(mode) | (item.isDirectory ? S_IFDIR : 0)))
                    .font(.callout.monospaced()).foregroundStyle(.secondary)
                TextField("", text: $octal)
                    .font(.callout.monospaced())
                    .frame(width: 48)
                    .multilineTextAlignment(.center)
                    .onSubmit(applyOctal)
                    .accessibilityLabel(Text("Permissions as number"))
            }
            .font(.callout)
            HStack {
                Text("Owner").foregroundStyle(.secondary)
                Spacer()
                // Changing the owner needs an administrator; Bamboo does not ask for one.
                Text(item.owner).textSelection(.enabled)
            }
            .font(.callout)
            HStack {
                Text("Group").foregroundStyle(.secondary)
                Spacer()
                if isLocal {
                    Picker("", selection: Binding(get: { group }, set: { setGroup($0) })) {
                        ForEach(groups, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 160)
                } else {
                    Text(item.group)
                }
            }
            .font(.callout)
            if isLocal {
                HStack {
                    Text("Locked").foregroundStyle(.secondary)
                    Spacer()
                    Toggle("", isOn: Binding(get: { locked }, set: { setLocked($0) })).labelsHidden().toggleStyle(.checkbox)
                }
                .font(.callout)
            }
            if let error { Text(error).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
        }
        .task(id: item) {
            mode = Self.bits(item.permissions)
            octal = String(mode, radix: 8)
            group = item.group
            error = nil
            locked = isLocal && ((try? item.url.resourceValues(forKeys: [.isUserImmutableKey]))?.isUserImmutable ?? false)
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

    /// "drwxr-x---" -> 0o750
    static func bits(_ symbolic: String) -> UInt32 {
        let chars = Array(symbolic.dropFirst())
        guard chars.count == 9 else { return 0 }
        var mode: UInt32 = 0
        for (i, c) in chars.enumerated() where c != "-" { mode |= UInt32(1) << UInt32(8 - i) }
        return mode
    }

    private func applyOctal() {
        guard octal.count == 3, let value = UInt32(octal, radix: 8) else {
            octal = String(mode, radix: 8)
            error = String(localized: "Type three digits from 0 to 7, for example 644.")
            return
        }
        setMode(value)
    }

    private func setMode(_ new: UInt32) {
        let old = mode
        mode = new
        octal = String(new, radix: 8)
        error = nil
        if isLocal {
            do {
                try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: new)], ofItemAtPath: item.url.path)
                onChange()
            } catch {
                mode = old
                octal = String(old, radix: 8)
                self.error = error.localizedDescription
            }
            return
        }
        let url = item.url
        Task.detached {
            do {
                try RemoteSessions.client(for: url).setPermissions(url.path, new)
                await MainActor.run { RemoteFiles.changed(url.deletingLastPathComponent().normalized) }
            } catch {
                await MainActor.run { mode = old; octal = String(old, radix: 8); self.error = error.localizedDescription }
            }
        }
    }

    private func setGroup(_ name: String) {
        guard name != group else { return }
        do {
            try FileManager.default.setAttributes([.groupOwnerAccountName: name], ofItemAtPath: item.url.path)
            group = name
            error = nil
            onChange()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func setLocked(_ on: Bool) {
        var values = URLResourceValues()
        values.isUserImmutable = on
        var url = item.url
        do {
            try url.setResourceValues(values)
            locked = on
            error = nil
            onChange()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
