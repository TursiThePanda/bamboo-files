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
