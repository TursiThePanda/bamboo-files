import AppKit
import Combine
import Network

/// Places that are lists, not folders: Recents, one list per tag, search results. They use bamboo:// URLs.
enum VirtualLocation {
    case recents
    case tag(String)
    /// Files whose name contains the text, in the folder and every folder below it.
    case search(String, in: URL)

    init?(_ url: URL) {
        guard url.scheme == "bamboo" else { return nil }
        switch url.host {
        case "recents": self = .recents
        case "tag":
            let name = url.path.drop(while: { $0 == "/" })
            guard !name.isEmpty else { return nil }
            self = .tag(String(name))
        case "search":
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "q" }?.value ?? ""
            guard !query.isEmpty, !url.path.isEmpty else { return nil }
            self = .search(query, in: URL(fileURLWithPath: url.path))
        default: return nil
        }
    }

    var url: URL {
        switch self {
        case .recents: return URL(string: "bamboo://recents")!
        case .tag(let name):
            var c = URLComponents()
            c.scheme = "bamboo"
            c.host = "tag"
            c.path = "/" + name
            return c.url!
        case .search(let text, let folder):
            var c = URLComponents()
            c.scheme = "bamboo"
            c.host = "search"
            c.path = folder.path
            c.queryItems = [URLQueryItem(name: "q", value: text)]
            return c.url!
        }
    }

    var title: String {
        switch self {
        case .recents: return String(localized: "Recents")
        case .tag(let name): return name
        case .search(let text, let folder): return String(localized: "“\(text)” in \(folder.displayName)", comment: "Search results title: the search text, then a folder name")
        }
    }

    var symbol: String {
        switch self {
        case .recents: return "clock"
        case .tag: return "tag"
        case .search: return "magnifyingglass"
        }
    }

    /// Runs the Spotlight query. Called off the main thread.
    func items(showHidden: Bool) -> [FileItem] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        switch self {
        case .recents:
            // Files (not folders or apps) opened in the last 30 days, like Finder's Recents.
            let query = "kMDItemLastUsedDate >= $time.today(-30) && kMDItemContentTypeTree != \"public.folder\" && kMDItemContentTypeTree != \"com.apple.application\""
            let paths = Spotlight.find(query, in: home)
                .filter { !$0.contains("/Library/") && !$0.contains("/.") }
            var list: [FileItem] = []
            for path in paths.prefix(400) {
                var item = FileItem(url: URL(fileURLWithPath: path))
                item.lastOpened = Spotlight.lastUsed(path)
                list.append(item)
            }
            return list
        case .tag(let name):
            let escaped = name.replacingOccurrences(of: "\"", with: "\\\"")
            return Spotlight.find("kMDItemUserTags == \"\(escaped)\"", in: nil)
                .filter { showHidden || !$0.contains("/.") }
                .map { FileItem(url: URL(fileURLWithPath: $0)) }
        case .search(let text, let folder):
            return Self.search(text, in: folder, showHidden: showHidden).map { FileItem(url: $0) }
        }
    }

    static let searchLimit = 2000

    /// Spotlight first (fast, the whole disk is indexed); a folder Spotlight does not index
    /// (network shares, external disks with indexing off) is walked instead.
    static func search(_ text: String, in folder: URL, showHidden: Bool) -> [URL] {
        let escaped = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let found = Spotlight.find("kMDItemFSName == \"*\(escaped)*\"cd", in: folder.path)
            .filter { showHidden || !$0.contains("/.") }
        if !found.isEmpty || !folder.path.hasPrefix("/Volumes/") {
            return found.prefix(searchLimit).map { URL(fileURLWithPath: $0) }
        }
        var results: [URL] = []
        let options: FileManager.DirectoryEnumerationOptions = showHidden ? [] : [.skipsHiddenFiles]
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: options) else { return [] }
        for case let url as URL in walker {
            if url.lastPathComponent.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) != nil {
                results.append(url)
                if results.count >= searchLimit { break }
            }
        }
        return results
    }
}

/// Spotlight through the system's mdfind tool.
enum Spotlight {
    static func find(_ query: String, in folder: String?) -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        process.arguments = (folder.map { ["-onlyin", $0] } ?? []) + [query]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    static func lastUsed(_ path: String) -> Date? {
        guard let item = MDItemCreate(nil, path as CFString) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }
}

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

    private init() {
        if let data = UserDefaults.standard.data(forKey: key), let saved = try? JSONDecoder().decode([Tag].self, from: data) {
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

    private func save() {
        if let data = try? JSONEncoder().encode(tags) { UserDefaults.standard.set(data, forKey: key) }
    }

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
            let index = Self.storedColors(of: item.url)[name] ?? 0
            // Not while a view is being drawn: publishing then is not allowed.
            DispatchQueue.main.async { MainActor.assumeIsolated { _ = TagStore.shared.add(name, colorIndex: index) } }
            return Self.color(index: index)
        }
    }

    /// "name" -> colour index, read from the file's own tag attribute.
    nonisolated static func storedColors(of url: URL) -> [String: Int] {
        let attribute = "com.apple.metadata:_kMDItemUserTags"
        let size = getxattr(url.path, attribute, nil, 0, 0, 0)
        guard size > 0 else { return [:] }
        var data = Data(count: size)
        let read = data.withUnsafeMutableBytes { getxattr(url.path, attribute, $0.baseAddress, size, 0, 0) }
        guard read == size,
              let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String] else { return [:] }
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
        guard alert.runModal() == .alertFirstButtonReturn else { return }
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
        let stored = storedColors(of: url)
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

extension Notification.Name {
    /// Tags of files changed (object: Set<URL> of their folders); tabs showing them reload.
    static let tagsChanged = Notification.Name("BambooTagsChanged")
}

/// Servers announced on the local network over Bonjour, the way Finder's Network section finds them.
@MainActor
final class NetworkBrowser: ObservableObject {
    static let shared = NetworkBrowser()

    struct Host: Identifiable, Hashable {
        let name: String
        var protocols: Set<NetProtocol>
        var id: String { name }
    }

    @Published private(set) var hosts: [Host] = []
    private var browsers: [NWBrowser] = []
    private var found: [String: Set<NetProtocol>] = [:]

    private let types: [(String, NetProtocol)] = [
        ("_smb._tcp", .smb), ("_nfs._tcp", .nfs), ("_webdav._tcp", .webdav), ("_webdavs._tcp", .webdav), ("_sftp-ssh._tcp", .sftp),
    ]

    func start() {
        guard browsers.isEmpty else { return }
        for (type, proto) in types {
            let browser = NWBrowser(for: .bonjour(type: type, domain: "local."), using: .tcp)
            browser.browseResultsChangedHandler = { results, _ in
                let names = results.compactMap { result -> String? in
                    if case .service(let name, _, _, _) = result.endpoint { return name }
                    return nil
                }
                Task { @MainActor in NetworkBrowser.shared.update(proto, names: Set(names)) }
            }
            browser.start(queue: .main)
            browsers.append(browser)
        }
    }

    private func update(_ proto: NetProtocol, names: Set<String>) {
        for (name, var set) in found {
            if !names.contains(name) { set.remove(proto) }
            found[name] = set.isEmpty ? nil : set
        }
        // This Mac announces itself too; leave it out like Finder does.
        let me = Foundation.Host.current().localizedName ?? ""
        for name in names where name != me { found[name, default: []].insert(proto) }
        hosts = found.map { Host(name: $0.key, protocols: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Connects the way Finder does: macOS asks for the login and lets the user pick a share.
    func connect(_ host: Host) async -> URL? {
        let proto: NetProtocol = host.protocols.contains(.smb) ? .smb : (host.protocols.contains(.nfs) ? .nfs
            : (host.protocols.contains(.webdav) ? .webdav : .sftp))
        if proto == .sftp {
            // ssh needs the computer's host name, which Bonjour gives when the service is resolved.
            // It cannot be guessed from the shown name: "Jarka’s MacBook Air" is Jarkas-MacBook-Air.local.
            guard let (hostName, port) = await BonjourResolver.resolve(name: host.name, type: "_sftp-ssh._tcp.") else {
                Alerts.error(String(localized: "Could not connect to \(host.name)", comment: "%@ is a server name"),
                             detail: String(localized: "The computer did not answer on the network. It may be asleep or have left the network."))
                return nil
            }
            var c = URLComponents()
            c.scheme = "sftp"
            c.host = hostName
            if port != 22 { c.port = port }
            c.path = "/"
            guard let url = c.url else { return nil }
            return RemoteTarget(url)?.url(path: "/~")
        }
        // A Bonjour service URL: smb://Name._smb._tcp.local
        let service = proto == .webdav ? "_webdav._tcp" : "_\(proto.rawValue)._tcp"
        var c = URLComponents()
        c.scheme = proto.scheme
        c.host = "\(host.name).\(service).local"
        c.path = "/"
        guard let url = c.url else { return nil }
        switch await NetMount.mount(url, user: nil, password: nil, soft: proto == .smb, allowUI: true) {
        case .success(let mounted):
            VolumesStore.shared.refresh()
            return mounted
        case .failure(let message):
            Alerts.error(String(localized: "Could not connect to \(host.name)", comment: "%@ is a server name"), detail: message)
            return nil
        case .cancelled:
            return nil
        }
    }
}

/// Resolves a Bonjour service to the computer's host name and port (NetService is the API that
/// gives the host name; Network.framework only gives addresses).
@MainActor
final class BonjourResolver: NSObject, NetServiceDelegate {
    private var service: NetService?
    private var continuation: CheckedContinuation<(String, Int)?, Never>?
    private static var running: [BonjourResolver] = []

    static func resolve(name: String, type: String, timeout: TimeInterval = 5) async -> (String, Int)? {
        let resolver = BonjourResolver()
        running.append(resolver)
        defer { running.removeAll { $0 === resolver } }
        return await withCheckedContinuation { continuation in
            resolver.continuation = continuation
            let service = NetService(domain: "local.", type: type, name: name)
            resolver.service = service
            service.delegate = resolver
            service.resolve(withTimeout: timeout)
        }
    }

    private func finish(_ result: (String, Int)?) {
        continuation?.resume(returning: result)
        continuation = nil
        service?.stop()
    }

    nonisolated func netServiceDidResolveAddress(_ sender: NetService) {
        let host = sender.hostName.map { $0.hasSuffix(".") ? String($0.dropLast()) : $0 }
        let port = sender.port
        MainActor.assumeIsolated { finish(host.map { ($0, port) }) }
    }

    nonisolated func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        MainActor.assumeIsolated { finish(nil) }
    }
}
