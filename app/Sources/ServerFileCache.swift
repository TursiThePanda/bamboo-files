import Foundation

/// Keeps the copies of opened and previewed server files from filling the disk (#13). Each one has a
/// folder of its own, <root>/<scheme>/<server>/<16 hex digits>/, whose date says when it was last used.
enum ServerFileCache {
    /// Enough for a few films; one of them alone may be larger than the 200 MB the phone thumbnails get.
    static let limit: Int64 = 1 << 30
    /// What was used in the last day stays whatever its size: it may still be open.
    static let recent: TimeInterval = 86_400
    /// The root also holds other caches. Nothing but these is looked at.
    private static let schemes = ["sftp", "ftp", "ftps", "s3", "mtp", "invalid"]

    static func touch(_ local: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: local.deletingLastPathComponent().path)
    }

    /// Removes the copies used longest ago until the rest fits. `keep`: paths of copies that stay (edits, open files).
    @discardableResult
    static func trim(_ root: URL, limit: Int64 = limit, keep: Set<String>, now: Date = Date()) -> [URL] {
        let fm = FileManager.default
        // By the hash in the folder's name: the same folder may be written in two ways (/var and /private/var).
        let keptFolders = Set(keep.map { (($0 as NSString).deletingLastPathComponent as NSString).lastPathComponent })
        var all: [(url: URL, used: Date, size: Int64)] = []
        func folders(_ url: URL) -> [URL] {
            ((try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])) ?? []).filter {
                let v = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                return v?.isDirectory == true && v?.isSymbolicLink != true
            }
        }
        func isCopy(_ url: URL) -> Bool { url.lastPathComponent.count == 16 && url.lastPathComponent.allSatisfy(\.isHexDigit) }
        for scheme in schemes {
            let first = folders(root.appendingPathComponent(scheme))
            for folder in scheme == "invalid" ? first : first.flatMap(folders) where isCopy(folder) {
                let inside = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.totalFileAllocatedSizeKey])) ?? []
                let size = inside.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0) }
                all.append((folder, date(folder), size))
            }
        }
        var total = all.reduce(Int64(0)) { $0 + $1.size }
        var removed: [URL] = []
        for item in all.sorted(by: { $0.used < $1.used }) where total > limit {
            guard !keptFolders.contains(item.url.lastPathComponent), now.timeIntervalSince(item.used) > recent,
                  // A download is on its way into it, or it was opened a moment ago.
                  !((try? fm.contentsOfDirectory(atPath: item.url.path)) ?? []).contains(where: { $0.hasPrefix("new-") }),
                  date(item.url) == item.used else { continue }
            if (try? fm.removeItem(at: item.url)) != nil { total -= item.size; removed.append(item.url) }
        }
        return removed
    }

    private static func date(_ url: URL) -> Date {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date) ?? .distantFuture
    }
}
