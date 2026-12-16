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
}
