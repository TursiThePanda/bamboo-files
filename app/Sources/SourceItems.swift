import Foundation

/// What a move needs of the place it takes items from.
protocol SourceStore {
    /// Removes one file or link (never a folder with things in it).
    func removeItem(_ path: String) throws
    /// Removes a folder only when nothing at all is in it; throws otherwise.
    func removeEmptyDirectory(_ path: String) throws
}

/// What a copy took from its source, item by item. A move takes away exactly these items: a link
/// that was skipped, a name that clashed on the Mac's disk or one that the server's listing left out
/// is still in the source afterwards, and so are the folders above it (#3, #62).
struct SourceItems {
    /// Files and links that arrived.
    private(set) var files: [String] = []
    /// Folders that were made at the destination, a parent before what is in it.
    private(set) var folders: [String] = []
    /// Items that did not arrive. A copy reports them too.
    private(set) var left: [String] = []
    /// Links inside a folder, which are never followed or copied to a server or a phone.
    private(set) var links: [String] = []
    /// Why an item of `left` did not arrive, where the server gave a reason.
    private(set) var reasons: [String: String] = [:]

    mutating func arrived(file: String) { files.append(file) }
    mutating func arrived(folder: String) { folders.append(folder) }
    mutating func leave(_ path: String, because reason: String? = nil) {
        left.append(path)
        reasons[path] = reason
    }
    mutating func skip(link: String) { links.append(link) }

    mutating func add(_ other: SourceItems) {
        files += other.files
        folders += other.folders
        left += other.left
        links += other.links
        reasons.merge(other.reasons) { $1 }
    }

    /// What was copied through `link`, a link to a folder. Only the link lies in the source; the
    /// files are somewhere else and stay there.
    mutating func add(_ inside: SourceItems, through link: String) {
        if inside.left.isEmpty && inside.links.isEmpty { files.append(link) }
        left += inside.left
        links += inside.links
        reasons.merge(inside.reasons) { $1 }
    }

    /// The end of a move. Throws `Stayed` when something is still in the source.
    func takeAway(from store: SourceStore) throws {
        for file in files { try store.removeItem(file) }
        var full: [String] = []
        for folder in folders.reversed() {
            do { try store.removeEmptyDirectory(folder) } catch { full.append(folder) }
        }
        if !left.isEmpty || !links.isEmpty { throw Stayed(names: Self.names(left + links, reasons)) }
        if let top = full.last { throw NotEmptied(folder: (top as NSString).lastPathComponent) }
    }

    /// The names for a message: the first few, then "…".
    static func names(_ paths: [String], _ reasons: [String: String] = [:]) -> String {
        let shown = paths.prefix(8).map { path in
            (path as NSString).lastPathComponent + (reasons[path].map { " (\($0))" } ?? "")
        }
        return (shown + (paths.count > shown.count ? ["…"] : [])).joined(separator: ", ")
    }

    struct Stayed: LocalizedError {
        let names: String
        var errorDescription: String? {
            String(localized: "Some items could not be copied, so they were left in the original folder: \(names)", comment: "After a move; %@ is a list of file names")
        }
    }

    struct NotEmptied: LocalizedError {
        let folder: String
        var errorDescription: String? {
            String(localized: "The items arrived, but the original folder “\(folder)” could not be removed. There may be items in it that Bamboo cannot show.", comment: "After a move; %@ is a folder name")
        }
    }

    /// After a copy of the local folder `src` to `target` that left links out: what of it is there.
    static func compare(_ src: URL, with target: URL) -> SourceItems {
        var items = SourceItems()
        var info = stat()
        guard lstat(src.path, &info) == 0 else { return items }
        switch info.st_mode & S_IFMT {
        case S_IFLNK: items.skip(link: src.path)
        case S_IFDIR:
            guard isThere(target), let names = try? FileManager.default.contentsOfDirectory(atPath: src.path) else {
                items.leave(src.path)
                return items
            }
            items.arrived(folder: src.path)
            for name in names.sorted() {
                items.add(compare(src.appendingPathComponent(name), with: target.appendingPathComponent(name)))
            }
        default:
            if isThere(target) { items.arrived(file: src.path) } else { items.leave(src.path) }
        }
        return items
    }

    /// Something has this name (a link that points nowhere too).
    static func isThere(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0
    }
}

/// This Mac.
struct LocalSource: SourceStore {
    func removeItem(_ path: String) throws {
        // unlink refuses a folder.
        guard unlink(path) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    }
    func removeEmptyDirectory(_ path: String) throws {
        guard rmdir(path) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    }
}
