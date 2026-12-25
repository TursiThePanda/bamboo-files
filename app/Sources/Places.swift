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
            self = .search(query, in: URL(fileURLWithPath: url.path, isDirectory: true))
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

    @MainActor var title: String {
        switch self {
        case .recents: return String(localized: "Recents")
        case .tag(let name): return name
        case .search(let text, let folder): return String(localized: "“\(text)” in \(ServerStore.shared.title(for: folder))", comment: "Search results title: the search text, then a folder name")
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
    /// `cancelled`: the tab went elsewhere or more was typed, so nobody waits for the finds any more.
    func items(showHidden: Bool, cancelled: () -> Bool = { false }) -> [FileItem] {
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
            return Self.search(text, in: folder, showHidden: showHidden, cancelled: cancelled).map { FileItem(url: $0) }
        }
    }

    static let searchLimit = 2000

    /// Spotlight first (fast, the whole disk is indexed); a folder Spotlight does not index
    /// (network shares, external disks with indexing off, hidden and temporary folders, folders
    /// taken out of the index in System Settings) is walked instead: "Nothing found" must be true.
    static func search(_ text: String, in folder: URL, showHidden: Bool, cancelled: () -> Bool = { false }) -> [URL] {
        let escaped = text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let found = Spotlight.find("kMDItemFSName == \"*\(escaped)*\"cd", in: folder.path)
            .filter { showHidden || !hidden($0, below: folder.path) }
        if !found.isEmpty || (!folder.path.hasPrefix("/Volumes/") && Spotlight.knows(folder.path)) {
            return found.prefix(searchLimit).map { URL(fileURLWithPath: $0) }
        }
        var results: [URL] = []
        let options: FileManager.DirectoryEnumerationOptions = showHidden ? [] : [.skipsHiddenFiles]
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: options) else { return [] }
        for case let url as URL in walker {
            if cancelled() { return [] }
            if url.lastPathComponent.range(of: text, options: [.caseInsensitive, .diacriticInsensitive]) != nil {
                results.append(url)
                if results.count >= searchLimit { break }
            }
        }
        return results
    }

    /// Hidden itself or in a hidden folder below the one searched. That one was opened by the
    /// person, so its own dot does not count.
    private static func hidden(_ path: String, below folder: String) -> Bool {
        (path.hasPrefix(folder + "/") ? String(path.dropFirst(folder.count)) : path).contains("/.")
    }
}

/// Spotlight through the system's mdfind tool.
enum Spotlight {
    static func find(_ query: String, in folder: String?) -> [String] {
        Tool.run("/usr/bin/mdfind", (folder.map { ["-onlyin", $0] } ?? []) + [query], errors: false)
            .output.split(separator: "\n").map(String.init)
    }

    /// Whether anything at all below the folder is in the index. No answer counts as no index.
    static func knows(_ folder: String) -> Bool {
        let count = Tool.run("/usr/bin/mdfind", ["-count", "-onlyin", folder, "kMDItemContentTypeTree == \"public.item\""], errors: false).output
        return (Int(count.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0) > 0
    }

    static func lastUsed(_ path: String) -> Date? {
        guard let item = MDItemCreate(nil, path as CFString) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }
}
