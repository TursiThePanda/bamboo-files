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
        case .recents: return "Recents"
        case .tag(let name): return name
        case .search(let text, let folder): return "“\(text)” in \(folder.displayName)"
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
    private let key = "extraTags"

    struct Tag: Identifiable, Hashable {
        let name: String
        let color: NSColor?
        var id: String { name }
    }

    @Published private(set) var tags: [Tag] = []
    private var extra: [String]

    private init() {
        extra = UserDefaults.standard.stringArray(forKey: key) ?? []
        rebuild()
    }

    private func rebuild() {
        // NSWorkspace's file labels are the system's colour tags in the user's language.
        let names = NSWorkspace.shared.fileLabels
        let colors = NSWorkspace.shared.fileLabelColors
        var list: [Tag] = []
        for i in names.indices where i > 0 {
            list.append(Tag(name: names[i], color: i < colors.count ? colors[i] : nil))
        }
        for name in extra where !list.contains(where: { $0.name == name }) {
            list.append(Tag(name: name, color: nil))
        }
        tags = list
    }

    func color(for name: String) -> NSColor? {
        if let tag = tags.first(where: { $0.name == name }) { return tag.color }
        // Tags written by an English Finder ("Red") on a system in another language.
        let english = ["Gray", "Green", "Purple", "Blue", "Yellow", "Red", "Orange"]
        if let i = english.firstIndex(of: name) {
            let colors = NSWorkspace.shared.fileLabelColors
            return i + 1 < colors.count ? colors[i + 1] : nil
        }
        return nil
    }

    func addCustom(_ name: String) {
        guard !tags.contains(where: { $0.name == name }) else { return }
        extra.append(name)
        UserDefaults.standard.set(extra, forKey: key)
        rebuild()
    }

    /// Adds the tag to every item, or removes it when all of them already have it.
    static func toggle(_ tag: String, on urls: [URL]) {
        let all = urls.allSatisfy { tags(of: $0).contains(tag) }
        for url in urls {
            var current = tags(of: url)
            if all { current.removeAll { $0 == tag } } else if !current.contains(tag) { current.append(tag) }
            do {
                try (url as NSURL).setResourceValue(current, forKey: .tagNamesKey)
            } catch {
                Alerts.error("Could not change the tags of “\(url.lastPathComponent)”", error)
            }
        }
    }

    static func tags(of url: URL) -> [String] {
        (try? url.resourceValues(forKeys: [.tagNamesKey]))?.tagNames ?? []
    }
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
            // ssh needs a host name, not the Bonjour service name; the announced name usually is one.
            let hostName = host.name.replacingOccurrences(of: " ", with: "-") + ".local"
            return SFTPTarget(URL(string: "sftp://\(hostName)/")!)?.url(path: "/~")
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
            if message != "Cancelled." { Alerts.error("Could not connect to \(host.name)", detail: message) }
            return nil
        }
    }
}
