import AppKit

/// The names under which copies are written until they are complete (#59), and what a crash left of them.
///
/// Every job has a token, which is a part of each of its temporary names. The folders it writes such names
/// into are noted in a small file before the first byte; the file goes when the job ends. A file that is
/// still there at the next start belongs to a run that crashed: only names with its token are removed.
final class UnfinishedCopies {
    static let prefix = ".bamboo-part-"
    static var notes: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(AppIdentity.id).appendingPathComponent("Unfinished Copies")
    }

    private let token = UUID().uuidString.prefix(8).lowercased()
    private let note: URL
    private var noted: Set<String> = []
    private var number = 0
    /// Something could not be removed: the next start tries again.
    private var waits = false
    /// A finished copy could not get a name of its own and is all there is: its note must go, or the next start would delete it.
    private var mustStay = false

    init(notes: URL = UnfinishedCopies.notes) {
        note = notes.appendingPathComponent("\(getpid())-\(token)")
    }

    /// A hidden name beside `target`. The folder is noted first; when that fails the copy goes on, only without
    /// being cleaned up after a crash.
    func name(beside target: URL) -> URL {
        let folder = target.deletingLastPathComponent()
        if noted.insert(folder.path).inserted {
            try? FileManager.default.createDirectory(at: note.deletingLastPathComponent(), withIntermediateDirectories: true)
            if noted.count == 1 { FileManager.default.createFile(atPath: note.path, contents: nil) }
            if let file = try? FileHandle(forWritingTo: note) {
                _ = try? file.seekToEnd()
                try? file.write(contentsOf: Data((folder.path + "\0").utf8))
                try? file.close()
            }
        }
        number += 1
        return folder.appendingPathComponent("\(Self.prefix)\(token)-\(number)")
    }

    func finished() {
        if !noted.isEmpty, !waits || mustStay { try? FileManager.default.removeItem(at: note) }
        noted = []
    }

    func removeLater() { waits = true }
    func keep() { mustStay = true }

    /// Something else got the name while the copy was on its way.
    struct NameTaken: LocalizedError {
        let name: String
        var errorDescription: String? {
            String(localized: "An item called “\(name)” appeared there in the meantime. It was left alone, and this one was not copied.", comment: "%@ is a file or folder name")
        }
    }

    /// Gives a finished copy its name. Never over an item that has it: throws `NameTaken` then.
    /// A locked item, or one that denies being deleted (Documents and the like do), could not be renamed: the
    /// lock and the access list are lifted for the moment of the rename.
    static func rename(_ part: URL, to target: URL) throws {
        func attempt() -> Int32 {
            if renamex_np(part.path, target.path, UInt32(RENAME_EXCL)) == 0 { return 0 }
            guard [ENOTSUP, EINVAL, ENOSYS].contains(errno) else { return errno }
            // A disk without that kind of rename (exFAT, some shares).
            var info = stat()
            guard lstat(target.path, &info) != 0 else { return EEXIST }
            return Darwin.rename(part.path, target.path) == 0 ? 0 : errno
        }
        var code = attempt()
        if code == EPERM || code == EACCES {
            var info = stat()
            guard lstat(part.path, &info) == 0 else { throw error(code) }
            let locks = info.st_flags & UInt32(UF_IMMUTABLE | UF_APPEND)
            if locks != 0 { lchflags(part.path, info.st_flags & ~locks) }
            let list = acl_get_link_np(part.path, ACL_TYPE_EXTENDED)
            defer { if let list { acl_free(UnsafeMutableRawPointer(list)) } }
            if list != nil, let none = acl_init(1) {
                acl_set_link_np(part.path, ACL_TYPE_EXTENDED, none)
                acl_free(UnsafeMutableRawPointer(none))
            }
            code = attempt()
            if code == 0 {
                if let list { acl_set_link_np(target.path, ACL_TYPE_EXTENDED, list) }
                if locks != 0 { lchflags(target.path, info.st_flags) }
            }
        }
        if code == EEXIST { throw NameTaken(name: target.lastPathComponent) }
        if code != 0 { throw error(code) }
    }

    private static func error(_ code: Int32) -> NSError { NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }

    /// Takes away an unfinished copy, with locked files and read-only folders in it. False when something of it stays.
    @discardableResult
    static func remove(_ part: URL) -> Bool {
        var info = stat()
        guard lstat(part.path, &info) == 0 else { return true }
        if (try? FileManager.default.removeItem(at: part)) != nil { return true }
        if let all = FileManager.default.enumerator(at: part, includingPropertiesForKeys: nil, options: []) {
            unlock(part)
            for case let item as URL in all { unlock(item) }
        }
        try? FileManager.default.removeItem(at: part)
        return lstat(part.path, &info) != 0
    }

    private static func unlock(_ url: URL) {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return }
        if info.st_flags & UInt32(UF_IMMUTABLE | UF_APPEND) != 0 { lchflags(url.path, info.st_flags & ~UInt32(UF_IMMUTABLE | UF_APPEND)) }
        if let none = acl_init(1) {
            acl_set_link_np(url.path, ACL_TYPE_EXTENDED, none)
            acl_free(UnsafeMutableRawPointer(none))
        }
        if info.st_mode & S_IFMT == S_IFDIR { chmod(url.path, info.st_mode & 0o7777 | 0o700) }
    }

    /// At the start, before any job: the notes of runs that no longer live.
    static func abandoned(in notes: URL = notes, isRunning: (pid_t) -> Bool) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: notes, includingPropertiesForKeys: nil)) ?? []).filter {
            guard let pid = $0.lastPathComponent.split(separator: "-").first.flatMap({ pid_t($0) }) else { return false }
            return pid == getpid() || !isRunning(pid)
        }
    }

    /// Removes what the copies of these notes left. A folder that is not there now (a disk that is not
    /// connected) keeps its note for the next start.
    static func clean(_ notes: [URL]) {
        let fm = FileManager.default
        for note in notes {
            guard let data = try? Data(contentsOf: note), let token = note.lastPathComponent.split(separator: "-").last, token.count == 8 else { continue }
            var waits = false
            for folder in Set(String(decoding: data, as: UTF8.self).split(separator: "\0").map(String.init)) {
                guard let names = try? fm.contentsOfDirectory(atPath: folder) else { waits = true; continue }
                for name in names where name.hasPrefix("\(prefix)\(token)-") {
                    if !remove(URL(fileURLWithPath: folder).appendingPathComponent(name)) { waits = true }
                }
            }
            let age = ((try? fm.attributesOfItem(atPath: note.path))?[.modificationDate] as? Date).map { Date().timeIntervalSince($0) } ?? 0
            if !waits || age > 90 * 86_400 { try? fm.removeItem(at: note) }
        }
    }

    static func isBamboo(_ pid: pid_t) -> Bool { NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == AppIdentity.id }

    @MainActor static func cleanAfterCrash() {
        let left = abandoned(isRunning: isBamboo)
        guard !left.isEmpty else { return }
        Task.detached(priority: .utility) { clean(left) }
    }
}
