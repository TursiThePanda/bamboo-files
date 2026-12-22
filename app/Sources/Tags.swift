import AppKit
import Combine
import Network
import Quartz
import SwiftUI
import UniformTypeIdentifiers

/// Finder tags: the seven colour tags plus any the user added in Bamboo.
@MainActor
final class TagStore: ObservableObject {
    static let shared = TagStore()
    private let key = "tagList"

    /// A tag in Bamboo's list. `colorIndex` is Finder's: 0 none, 1 gray, 2 green, 3 purple,
    /// 4 blue, 5 yellow, 6 red, 7 orange (the same order as NSWorkspace.fileLabelColors).
    struct Tag: Identifiable, Hashable, Codable {
        var name: String
        var colorIndex: Int
        var id: String { name }
        var color: NSColor? { TagStore.color(index: colorIndex) }
    }

    /// The colours a tag can have, with Finder's names; index 0 is "no colour".
    nonisolated static let colorNames = ["None", "Gray", "Green", "Purple", "Blue", "Yellow", "Red", "Orange"]
    /// The same colours named in the user's language, for showing. `colorNames` stays English: it
    /// matches tags an English Finder wrote.
    nonisolated static var colorTitles: [String] {
        [String(localized: "None", comment: "Tag colour: no colour"), String(localized: "Gray", comment: "Tag colour"),
         String(localized: "Green", comment: "Tag colour"), String(localized: "Purple", comment: "Tag colour"),
         String(localized: "Blue", comment: "Tag colour"), String(localized: "Yellow", comment: "Tag colour"),
         String(localized: "Red", comment: "Tag colour"), String(localized: "Orange", comment: "Tag colour")]
    }

    nonisolated static func color(index: Int) -> NSColor? {
        let colors = NSWorkspace.shared.fileLabelColors
        return index > 0 && index < colors.count ? colors[index] : nil
    }

    /// In the order shown in the sidebar and the Tags menu; edited in Settings > Tags.
    @Published private(set) var tags: [Tag] = []

    private let writer: SavedList.Writer<Tag>

    private init() {
        let stored = SavedList.load(Tag.self, key: key)
        writer = SavedList.Writer(key: key, base: stored ?? []) { SavedListAlert.askStartOver(.tags) }
        if let saved = stored {
            tags = saved
        } else {
            // First run: the system's colour tags in the user's language, then the tags Bamboo
            // added before it kept its own list.
            let names = NSWorkspace.shared.fileLabels
            var list = names.indices.dropFirst().map { Tag(name: names[$0], colorIndex: $0) }
            for name in UserDefaults.standard.stringArray(forKey: "extraTags") ?? [] where !list.contains(where: { $0.name == name }) {
                list.append(Tag(name: name, colorIndex: 0))
            }
            tags = list
            save()
        }
    }

    private func save() { writer.save(tags) }

    func color(for name: String) -> NSColor? {
        if let tag = tags.first(where: { $0.name == name }) { return tag.color }
        // Tags written by an English Finder ("Red") on a system in another language.
        if let i = Self.colorNames.firstIndex(of: name), i > 0 { return Self.color(index: i) }
        return nil
    }

    /// The colours of an item's tags. A tag Bamboo does not know yet (set by Finder or another
    /// Mac) takes the colour stored with the file and joins the list, the way Finder's list grows.
    func colors(of item: FileItem) -> [NSColor] {
        item.tags.compactMap { name in
            if tags.contains(where: { $0.name == name }) || Self.colorNames.contains(name) { return color(for: name) }
            guard item.url.isFileURL else { return nil }
            // BAM-147: not a read of the file's attribute while a view is drawn (a share answers
            // slowly). The colour is read off the main thread; the tag joins the list when it
            // is known. The grid cell observes the store and the list reloads its name column
            // on a change, so the dot shows then.
            learn(name, from: item.url)
            return nil
        }
    }

    private var learning: Set<String> = []

    private func learn(_ name: String, from url: URL) {
        guard learning.insert(name).inserted else { return }
        Task { @MainActor in
            let stored = try? await offMainBlocking(qos: .utility) { Self.storedColors(of: url) }
            // A failed read (share gone, file gone) adds nothing, so a wrong colour is never kept.
            if let stored { _ = TagStore.shared.add(name, colorIndex: stored[name] ?? 0) }
            learning.remove(name)
        }
    }

    /// "name" -> colour index, read from the file's own tag attribute.
    nonisolated static func storedColors(of url: URL) -> [String: Int]? {
        let attribute = "com.apple.metadata:_kMDItemUserTags"
        let size = getxattr(url.path, attribute, nil, 0, 0, 0)
        if size < 0 { return errno == ENOATTR ? [:] : nil }
        guard size > 0 else { return [:] }
        var data = Data(count: size)
        let read = data.withUnsafeMutableBytes { getxattr(url.path, attribute, $0.baseAddress, size, 0, 0) }
        guard read == size else { return nil }
        guard let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String] else { return [:] }
        var result: [String: Int] = [:]
        for entry in list {
            let parts = entry.split(separator: "\n", maxSplits: 1).map(String.init)
            guard let name = parts.first else { continue }
            result[name] = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        }
        return result
    }

    // MARK: Editing the list (sidebar and Settings)

    @discardableResult
    func add(_ name: String, colorIndex: Int = 0) -> Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !tags.contains(where: { $0.name == clean }) else { return false }
        tags.append(Tag(name: clean, colorIndex: colorIndex))
        save()
        return true
    }

    func addCustom(_ name: String) { add(name) }

    func move(from source: IndexSet, to destination: Int) {
        tags.move(fromOffsets: source, toOffset: destination)
        save()
    }

    /// Renames the tag here and on every file that has it.
    func rename(_ old: String, to new: String) {
        let clean = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean != old, let i = tags.firstIndex(where: { $0.name == old }) else { return }
        guard !tags.contains(where: { $0.name == clean }) else {
            Alerts.error(String(localized: "A tag called “\(clean)” already exists.", comment: "%@ is a tag name"))
            return
        }
        tags[i].name = clean
        save()
        rewriteFiles(having: old) { names in names.map { $0 == old ? clean : $0 } }
    }

    /// Changes the colour here and on every file that has the tag, so Finder shows it too.
    func setColor(_ index: Int, for name: String) {
        guard let i = tags.firstIndex(where: { $0.name == name }), tags[i].colorIndex != index else { return }
        tags[i].colorIndex = index
        save()
        rewriteFiles(having: name) { $0 }
    }

    /// Asks, then removes the tag from the list and from every file that has it (as Finder does).
    func delete(_ name: String) {
        // Spotlight can take a moment: ask it off the main thread, then ask the user.
        Task {
            let files = await Task.detached { Self.files(having: name) }.value
            confirmDelete(name, files: files)
        }
    }

    private func confirmDelete(_ name: String, files: [URL]) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Delete the tag “\(name)”?", comment: "%@ is a tag name")
        alert.informativeText = files.isEmpty
            ? String(localized: "No file has it.", comment: "No file has this tag")
            : String(localized: "It is removed from \(files.count) items too. The items themselves stay.", comment: "Deleting a tag; the number counts the files that have it")
        alert.addButton(withTitle: String(localized: "Delete Tag"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard DestructiveAsk.confirm(alert) else { return }
        tags.removeAll { $0.name == name }
        save()
        rewriteFiles(having: name) { names in names.filter { $0 != name } }
    }

    /// Files with the tag, found by Spotlight.
    nonisolated static func files(having name: String) -> [URL] {
        let escaped = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return Spotlight.find("kMDItemUserTags == \"\(escaped)\"", in: nil).map { URL(fileURLWithPath: $0) }
    }

    private func rewriteFiles(having name: String, _ change: @escaping @Sendable ([String]) -> [String]) {
        let colors = Dictionary(uniqueKeysWithValues: tags.map { ($0.name, $0.colorIndex) })
        Task.detached {
            let files = Self.files(having: name)
            var failed = 0
            for url in files {
                do { try Self.write(change(Self.tags(of: url)), to: url, colors: colors) } catch { failed += 1 }
            }
            await MainActor.run { [failed] in
                Self.changed(files)
                // A read-only volume, for example: say so once instead of failing silently.
                if failed > 0 {
                    Alerts.error(String(localized: "The tag could not be changed on \(failed) items", comment: "The number counts files"),
                                 detail: String(localized: "They may be on a disk that cannot be written to."))
                }
            }
        }
    }

    // MARK: Tags on files

    /// Adds the tag to every item, or removes it when all of them already have it.
    static func toggle(_ tag: String, on urls: [URL]) {
        let all = urls.allSatisfy { tags(of: $0).contains(tag) }
        let colors = Dictionary(uniqueKeysWithValues: shared.tags.map { ($0.name, $0.colorIndex) })
        for url in urls {
            var current = tags(of: url)
            if all { current.removeAll { $0 == tag } } else if !current.contains(tag) { current.append(tag) }
            do {
                try write(current, to: url, colors: colors)
            } catch {
                Alerts.error(String(localized: "Could not change the tags of “\(url.lastPathComponent)”", comment: "%@ is a file name"), error)
            }
        }
        changed(urls)
    }

    nonisolated static func tags(of url: URL) -> [String] {
        (try? url.resourceValues(forKeys: [.tagNamesKey]))?.tagNames ?? []
    }

    /// Writes the tags the way Finder does: the extended attribute com.apple.metadata:_kMDItemUserTags,
    /// a binary plist of "name\n<colour index>". NSURL's tagNamesKey drops the colour, and then
    /// Finder shows a tag Bamboo made without one.
    nonisolated static func write(_ names: [String], to url: URL, colors: [String: Int]) throws {
        let attribute = "com.apple.metadata:_kMDItemUserTags"
        let path = url.path
        if names.isEmpty {
            if removexattr(path, attribute, 0) != 0 && errno != ENOATTR { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            return
        }
        // A tag Bamboo does not know keeps the colour the file already has for it.
        let stored = storedColors(of: url) ?? [:]
        let entries = names.map { name -> String in
            let index = colors[name] ?? stored[name] ?? colorNames.firstIndex(of: name) ?? 0
            return index > 0 ? "\(name)\n\(index)" : name
        }
        let data = try PropertyListSerialization.data(fromPropertyList: entries, format: .binary, options: 0)
        let rc = data.withUnsafeBytes { setxattr(path, attribute, $0.baseAddress, data.count, 0, 0) }
        if rc != 0 {
            // A file system without extended attributes of this kind: let Foundation try its way.
            try (url as NSURL).setResourceValue(names, forKey: .tagNamesKey)
        }
    }

    /// The folders of these items (and tag views) show the new tags. A tag change touches the file,
    /// not its folder, so the folder watcher does not see it.
    static func changed(_ urls: [URL]) {
        let folders = Set(urls.map { $0.deletingLastPathComponent().normalized })
        NotificationCenter.default.post(name: .tagsChanged, object: folders)
    }
}

/// Right-click on a tag in the sidebar: rename, colour, delete.
struct TagMenu: View {
    let tag: TagStore.Tag

    var body: some View {
        Button("Rename “\(tag.name)”…") {
            if let name = Alerts.ask(String(localized: "Rename the tag “\(tag.name)”"), value: tag.name, button: String(localized: "Rename")) {
                TagStore.shared.rename(tag.name, to: name)
            }
        }
        Picker("Colour", selection: Binding(get: { tag.colorIndex }, set: { TagStore.shared.setColor($0, for: tag.name) })) {
            ForEach(TagStore.colorNames.indices, id: \.self) { i in
                if let color = TagStore.color(index: i) {
                    Label { Text(TagStore.colorTitles[i]) } icon: { Image(nsImage: TagDot.image(color)) }.tag(i)
                } else {
                    Text(TagStore.colorTitles[i]).tag(i)
                }
            }
        }
        Divider()
        Button("New Tag…") {
            if let name = Alerts.ask(String(localized: "New tag"), value: "", button: String(localized: "Add")) { TagStore.shared.add(name) }
        }
        Button("Delete Tag “\(tag.name)”…", role: .destructive) { TagStore.shared.delete(tag.name) }
    }
}
