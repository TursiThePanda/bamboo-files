import Foundation

/// A second copy of every edited server file that has not reached the server yet (#77). The copy
/// the person edits lies in ~/Library/Caches, which macOS may clear when the disk is short of
/// space, and it cannot be moved: the editor has it open under that path. So its content is kept
/// in Application Support too, and put back when the first one is gone. On APFS this is a clone:
/// instant, and no space until the two differ.
struct UnsentCopies {
    /// The folder of the copies that are edited.
    let cache: URL
    /// The folder of the second copies, laid out like `cache`.
    let store: URL

    static var standard: UnsentCopies {
        UnsentCopies(cache: RemoteFiles.cacheRoot,
                     store: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                        .appendingPathComponent(AppIdentity.id).appendingPathComponent("Unsent Edits"))
    }

    /// Where the second copy of `local` is; nil for a path outside the cache.
    func place(of local: URL) -> URL? {
        let root = cache.standardizedFileURL.path + "/", path = local.standardizedFileURL.path
        guard path.hasPrefix(root), path.count > root.count else { return nil }
        return store.appendingPathComponent(String(path.dropFirst(root.count)))
    }

    private static func stamp(_ url: URL) -> (Int, Int, off_t)? {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        return (info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec, info.st_size)
    }

    /// Whether the second copy is as the first one is now.
    func isKept(_ local: URL) -> Bool {
        guard let place = place(of: local), let a = Self.stamp(local), let b = Self.stamp(place) else { return false }
        return a == b
    }

    func exists(_ local: URL) -> Bool { place(of: local).map { FileManager.default.fileExists(atPath: $0.path) } ?? false }

    /// Brings the second copy up to date. The one before it stays until the new one is complete.
    func keep(_ local: URL) throws {
        guard let place = place(of: local), !isKept(local) else { return }
        let fm = FileManager.default
        try fm.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fresh = place.deletingLastPathComponent().appendingPathComponent(".new-" + UUID().uuidString)
        do {
            try fm.copyItem(at: local, to: fresh)
            guard rename(fresh.path, place.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        } catch {
            try? fm.removeItem(at: fresh)
            throw error
        }
    }

    /// Puts the content back when the copy in the cache is gone. True when it did. Never writes over a file,
    /// and a copy that broke off never lies under the name where edits are looked for.
    func restore(_ local: URL) -> Bool {
        let fm = FileManager.default
        guard let place = place(of: local), !fm.fileExists(atPath: local.path), fm.fileExists(atPath: place.path) else { return false }
        let folder = local.deletingLastPathComponent(), fresh = folder.appendingPathComponent(".back-" + UUID().uuidString)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        // moveItem never writes over a file, either; it is for disks that do not know the exclusive rename.
        guard (try? fm.copyItem(at: place, to: fresh)) != nil,
              renamex_np(fresh.path, local.path, UInt32(RENAME_EXCL)) == 0
                || ([ENOTSUP, EINVAL].contains(errno) && (try? fm.moveItem(at: fresh, to: local)) != nil) else {
            try? fm.removeItem(at: fresh)
            return false
        }
        return true
    }

    /// The server has the edit, or the person gave it up.
    func drop(_ local: URL) {
        guard let place = place(of: local), exists(local) else { return }
        try? FileManager.default.removeItem(at: place)
        // The folders above it, as long as they are empty.
        var folder = place.deletingLastPathComponent()
        while folder.path.hasPrefix(store.path), rmdir(folder.path) == 0 { folder.deleteLastPathComponent() }
    }
}
