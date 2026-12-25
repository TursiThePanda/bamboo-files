import Foundation

/// What the app may ask the sandboxed archive service (DESIGN.md "7-Zip in a sandbox", BAM-29).
/// The archive arrives as file descriptors; the service never gets a path to open. It unpacks
/// inside its own container and the app moves the result out, treating it as untrusted.
@objc protocol ArchiverProtocol {
    /// Hands a session its archive: `parts` are read-only handles on the archive (several for a
    /// split set, in order), `names` their file names. Each is cloned (or copied) into the
    /// session's folder under its name. Replies with an empty string when it worked, else the failing step and errno.
    func prepare(session: String, names: [String], parts: [FileHandle], reply: @escaping @Sendable (String) -> Void)
    /// True when the archive needs a password (names hidden, or a file in it is encrypted).
    func isEncrypted(session: String, reply: @escaping @Sendable (Bool) -> Void)
    /// Unpacks into the session's output folder with `tool` (an ArchiverTool). `status`: 0 done, 1 wrong or missing password,
    /// 2 cancelled, 3 failed (`message` has the text). `output` is the folder, in the service's container.
    func extract(session: String, tool: Int, password: String?, reply: @escaping @Sendable (Int, String, String) -> Void)
    func cancel(session: String)
    /// Deletes the session's folder.
    func close(session: String)
#if ARCHIVER_TESTING
    /// Test build only: whether the service can read, and write next to, a path outside its container.
    func probe(path: String, reply: @escaping @Sendable (Bool, Bool) -> Void)
#endif
}

extension NSXPCInterface {
    /// File handles inside an array must be allowed explicitly, on both ends of the connection.
    static func archiver() -> NSXPCInterface {
        let i = NSXPCInterface(with: ArchiverProtocol.self)
        let prepare = #selector(ArchiverProtocol.prepare(session:names:parts:reply:))
        i.setClasses(NSSet(array: [NSArray.self, NSString.self]) as! Set<AnyHashable>, for: prepare, argumentIndex: 1, ofReply: false)
        i.setClasses(NSSet(array: [NSArray.self, FileHandle.self]) as! Set<AnyHashable>, for: prepare, argumentIndex: 2, ofReply: false)
        return i
    }
}

/// What unpacks the archive in the service. The system tools are Apple-signed and take on the
/// service's sandbox as its children; 7-Zip is signed to inherit it.
enum ArchiverTool {
    static let sevenZip = 0, ditto = 1, tar = 2
}

enum ArchiverStatus {
    static let done = 0, password = 1, cancelled = 2, failed = 3
    /// What `prepare` answers when the archive does not fit on the disk it is copied to.
    static let noSpace = "no space"
}

/// Folders an archive stored without write permission (0555): nothing can be taken out of such a
/// folder, and it cannot be moved itself, since a move changes its "..".
enum ReadOnlyTree {
    private static func mode(_ url: URL) -> mode_t? {
        var info = stat()
        guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR else { return nil }
        return info.st_mode & 0o7777
    }

    /// Moves an item under a free name; a read-only folder keeps its permissions.
    static func move(_ item: URL, to target: URL) throws {
        guard let mode = mode(item), mode & S_IWUSR == 0 else { return try FileManager.default.moveItem(at: item, to: target) }
        guard lchmod(item.path, mode | S_IRWXU) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        do { try FileManager.default.moveItem(at: item, to: target) } catch { lchmod(item.path, mode); throw error }
        lchmod(target.path, mode)
    }

    /// Removes a folder of Bamboo's own with everything in it.
    static func remove(_ url: URL) {
        if (try? FileManager.default.removeItem(at: url)) != nil { return }
        unlock(url, depth: 0)
        try? FileManager.default.removeItem(at: url)
    }

    private static func unlock(_ folder: URL, depth: Int) {
        // Never through a link: `mode` answers for real folders only.
        guard depth < 500, let mode = mode(folder) else { return }
        if mode & S_IRWXU != S_IRWXU { lchmod(folder.path, mode | S_IRWXU) }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
            unlock(folder.appendingPathComponent(name), depth: depth + 1)
        }
    }
}
