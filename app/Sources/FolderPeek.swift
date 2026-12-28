import Foundation
import UniformTypeIdentifiers

/// Which files of a folder are shown on its icon (FolderPreview.swift draws them). Everything here asks
/// the disk and runs off the main thread; no drawing, so it is tested alone (scripts/test.sh).
enum FolderPeek {
    /// A folder of a hundred thousand files is not read to the end for its icon.
    static let maxEntries = 2000

    /// Pictures and films first, then documents, then music (its cover). Nil: never shown.
    static func rank(_ name: String) -> Int? {
        guard !name.hasPrefix("."), let type = UTType(filenameExtension: (name as NSString).pathExtension) else { return nil }
        if type.conforms(to: .image) || type.conforms(to: .movie) { return 0 }
        if type.conforms(to: .audio) { return 2 }
        return type.conforms(to: .content) || type.conforms(to: .text) ? 1 : nil
    }

    static func ordered(_ names: [String]) -> [String] {
        var ranked: [(name: String, rank: Int)] = []
        for name in names { if let rank = rank(name) { ranked.append((name, rank)) } }
        ranked.sort { a, b in
            if a.rank != b.rank { return a.rank < b.rank }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        return ranked.map(\.name)
    }

    /// Places where macOS asks the user before an app may look (FileAccess): without Full Disk Access their
    /// folders keep the plain icon, since a question for each icon on screen is worse than no preview.
    static func isGuarded(_ path: String, home: String) -> Bool {
        let roots = ["Desktop", "Documents", "Downloads", "Library"].map { home + "/" + $0 } + ["/Volumes"]
        return roots.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    enum Place { case disk, share, other }

    /// Answered from the kernel's table, the volume itself is not asked. A connected share counts only inside:
    /// its own icon among the volumes must not wake it. Other mounts (a phone, a mounted cloud) are left alone.
    static func place(of path: String, mounts: [String: MountTable.Entry]) -> Place {
        let mount = mounts.keys.filter { $0 == "/" || path == $0 || path.hasPrefix($0 + "/") }.max { $0.count < $1.count }
        guard let mount, let entry = mounts[mount] else { return .other }
        if entry.from.hasPrefix("/dev/") { return .disk }
        return path != mount && ["smbfs", "nfs", "afpfs", "webdav"].contains(entry.type) ? .share : .other
    }

    /// The user's own icon or colour of a folder, or the system's sign on Pictures, Documents and the like.
    static func hasOwnIcon(_ path: String) -> Bool {
        if access(path + "/.localized", F_OK) == 0 { return true }
        var info = [UInt8](repeating: 0, count: 32)
        if getxattr(path, "com.apple.FinderInfo", &info, 32, 0, XATTR_NOFOLLOW) >= 10, info[8] & 0x04 != 0 { return true }
        let size = listxattr(path, nil, 0, XATTR_NOFOLLOW)
        guard size > 0 else { return false }
        var names = [CChar](repeating: 0, count: size)
        let got = listxattr(path, &names, size, XATTR_NOFOLLOW)
        guard got > 0 else { return false }
        // Customize Folder of macOS 26: a symbol or an emoji.
        return names.prefix(got).split(separator: 0).contains { part in
            let name = String(decoding: part.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            return name.hasPrefix("com.apple.icon.folder")
        }
    }

    /// Not downloaded from iCloud or another cloud: looking inside would download it.
    private static func isDataless(_ st: stat) -> Bool { st.st_flags & UInt32(SF_DATALESS) != 0 }

    struct Look: Sendable {
        /// The best files with their dates.
        var files: [(url: URL, modified: Date)] = []
        /// There are folders among the entries that were read.
        var hasFolders = false
    }

    /// An app or a document that is a folder on the disk (Pages, a photo library) does not count as one.
    private static func isPlainFolder(_ name: String) -> Bool {
        // @eaDir, #recycle: a NAS keeps its own things there.
        guard let first = name.first, !".@#".contains(first) else { return false }
        let ext = (name as NSString).pathExtension
        guard !ext.isEmpty, let type = UTType(filenameExtension: ext, conformingTo: .directory) else { return true }
        return !type.conforms(to: .package) && !type.conforms(to: .bundle)
    }

    /// What the icon shows of the folder, at most `limit` files; empty when it keeps its plain icon.
    static func look(in path: String, limit: Int, mounts: [String: MountTable.Entry] = MountTable.entries()) -> Look {
        var st = stat()
        guard place(of: path, mounts: mounts) != .other, lstat(path, &st) == 0, st.st_mode & S_IFMT == S_IFDIR, !isDataless(st),
              !hasOwnIcon(path), let dir = opendir(path) else { return Look() }
        defer { closedir(dir) }
        var look = Look(), names: [String] = [], seen = 0
        while seen < maxEntries, let entry = readdir(dir) {
            seen += 1
            let isFolder = entry.pointee.d_type == UInt8(DT_DIR)
            guard entry.pointee.d_type == UInt8(DT_REG) || (isFolder && !look.hasFolders) else { continue }
            let length = Int(entry.pointee.d_namlen)
            // By the address: the entry is only as long as its name, not as the whole field.
            guard let start = MemoryLayout<dirent>.offset(of: \.d_name) else { continue }
            let name = String(decoding: UnsafeRawBufferPointer(start: UnsafeRawPointer(entry) + start, count: length), as: UTF8.self)
            if isFolder { look.hasFolders = isPlainFolder(name) } else { names.append(name) }
        }
        for name in ordered(names) where look.files.count < limit {
            let file = path + "/" + name
            var st = stat()
            guard lstat(file, &st) == 0, st.st_size > 0, st.st_flags & UInt32(UF_HIDDEN) == 0, !isDataless(st) else { continue }
            let date = Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9)
            look.files.append((URL(fileURLWithPath: file, isDirectory: false), date))
        }
        return look
    }
}
