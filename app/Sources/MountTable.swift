import Foundation

/// The kernel's mount table. getmntinfo with MNT_NOWAIT answers from what the kernel already
/// knows, so unlike statfs or a file lookup it never waits for a server that does not answer.
enum MountTable {
    struct Entry: Sendable {
        let type: String
        /// What was mounted: //user@host/share, host:/path, a device.
        let from: String
        /// Not marked as one the Finder leaves out (MNT_DONTBROWSE).
        var isBrowsable = true
    }

    /// Mount point path -> entry.
    static func entries() -> [String: Entry] {
        Dictionary(list(), uniquingKeysWith: { _, last in last })
    }

    /// The same in the table's order. getfsstat into a buffer of its own: getmntinfo keeps one buffer for
    /// the whole process, and this is asked from several threads.
    static func list() -> [(String, Entry)] {
        let n = Int(getfsstat(nil, 0, MNT_NOWAIT))
        guard n > 0 else { return [] }
        let room = n + 8   // a volume mounted between the two calls
        let table = UnsafeMutablePointer<statfs>.allocate(capacity: room)
        defer { table.deallocate() }
        let got = Int(getfsstat(table, Int32(room * MemoryLayout<statfs>.stride), MNT_NOWAIT))
        return (0..<max(0, min(got, room))).map { i in
            (string(table[i].f_mntonname), Entry(type: string(table[i].f_fstypename), from: string(table[i].f_mntfromname),
                                                 isBrowsable: table[i].f_flags & UInt32(MNT_DONTBROWSE) == 0))
        }
    }

    static func isMountPoint(_ path: String) -> Bool { entries()[path] != nil }

    /// The name of the disk that is mounted at this item, or somewhere inside it: deleting the item would
    /// delete everything on that disk (#105). Nil for an ordinary item. Asks only for the real path of the
    /// folder the item is in.
    static func disk(at url: URL) -> String? {
        let folder = url.deletingLastPathComponent().path
        let real = realpath(folder, nil).map { p in defer { free(p) }; return String(cString: p) } ?? folder
        let paths = Set([url.plainPath, (real as NSString).appendingPathComponent(url.lastPathComponent)])
        // The outermost one: a disk may have others inside.
        let found = entries().keys.filter { mount in paths.contains { mount == $0 || mount.hasPrefix($0 + "/") } }.min { $0.count < $1.count }
        return found.map { ($0 as NSString).lastPathComponent }
    }

    /// A path under /Volumes is usable when the volume it is on is mounted, and so is a path on a volume
    /// mounted anywhere else. Asked without touching the volume itself: one that sleeps or has stopped
    /// answering would hold the caller (#35, #101). Elsewhere the file system is the start-up disk and simply asked.
    static func isAvailable(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        let mounts = entries()
        if parts.count >= 2, parts[0] == "Volumes" { return mounts["/Volumes/" + parts[1]] != nil }
        if mounts.keys.contains(where: { $0 != "/" && (path == $0 || path.hasPrefix($0 + "/")) }) { return true }
        return FileManager.default.fileExists(atPath: path)
    }

    private static func string<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}

/// A disk, a share or a phone among items to delete: never deleted with everything on it (#105).
struct MountedDisk: LocalizedError {
    let name: String
    var errorDescription: String? {
        String(localized: "The disk “\(name)” is connected there, and deleting would delete everything on it. Eject it first.", comment: "%@ is a disk name")
    }
}
