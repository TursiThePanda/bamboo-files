import Foundation

// What every server protocol shares: the address of a server (RemoteTarget), what a listing holds
// (RemoteEntry, RemoteAttributes), the errors, and the RemoteClient protocol that SFTPClient,
// S3Client and FTPClient implement. RemoteSessions hands out the live client for an address.
//
// The types were first written for SFTP and were named after it; FTP and S3 reuse them.

/// Which server and account a server address means: sftp:// or ftp:// (user@host), s3:// (access key@endpoint).
struct RemoteTarget: Hashable, Sendable {
    let scheme: String
    let host: String
    let port: Int?
    let user: String?

    init?(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), ["sftp", "s3", "ftp", "mtp"].contains(scheme),
              let host = url.host, Self.isPlainName(host) else { return nil }
        if let user = url.user?.removingPercentEncoding ?? url.user, !user.isEmpty, !Self.isPlainName(user) { return nil }
        self.scheme = scheme
        self.host = host
        self.port = url.port
        self.user = url.user?.removingPercentEncoding ?? url.user
    }

    /// A host or user name that ssh cannot take for one of its options: "-oProxyCommand=..." as a
    /// host would run a command. No leading dash, no spaces or control characters.
    static func isPlainName(_ s: String) -> Bool {
        !s.isEmpty && !s.hasPrefix("-")
            && s.unicodeScalars.allSatisfy { !CharacterSet.whitespacesAndNewlines.contains($0) && !CharacterSet.controlCharacters.contains($0) }
    }

    /// user@host:port, as people write it (shown in password dialogs).
    var display: String { "\(user.map { $0 + "@" } ?? "")\(host)\(port.map { ":\($0)" } ?? "")" }

    /// One session per key, shared by every tab on that server.
    var key: String { scheme == "sftp" ? display : "\(scheme)://\(display)" }

    /// The same server with another path.
    func url(path: String) -> URL {
        var c = URLComponents()
        c.scheme = scheme
        c.user = user
        c.host = host
        c.port = port
        // With a host the path must start with "/", or there is no URL at all: a server that answered with a
        // relative path ended the app here (#139).
        c.path = path.hasPrefix("/") ? path : "/" + path
        return c.url!
    }
}

struct RemoteAttributes: Sendable {
    /// As the server sent it, which may be any number. Count with `byteCount`.
    var size: UInt64?
    /// The size as a number of bytes; nil when the server did not say, or said one that no file can have
    /// (2^63 and above, such as a -1 written without its sign, ended the app: #140).
    var byteCount: Int64? { size.flatMap { Int64(exactly: $0) } }
    var uid: UInt32?
    var gid: UInt32?
    var permissions: UInt32?
    var accessTime: UInt32?
    var modifyTime: UInt32?

    var isDirectory: Bool { (permissions ?? 0) & 0o170000 == 0o040000 }
    /// Set when list() replaced a link's own attributes by its target's (so the link shows as a folder).
    var wasLink = false
    var isSymlink: Bool { wasLink || (permissions ?? 0) & 0o170000 == 0o120000 }
    /// A real folder, not a link to one: the only kind to merge into or to search through.
    var isRealFolder: Bool { isDirectory && !isSymlink }
    /// A date as servers keep it. Nil for one before 1970 or after 2106, which some servers send for "no
    /// date" (1601, 31 December 1969): it does not fit, and turning it into a number ended the app (#111).
    static func time(_ date: Date) -> UInt32? { UInt32(exactly: date.timeIntervalSince1970.rounded(.down)) }
    var modified: Date? { modifyTime.map { Date(timeIntervalSince1970: TimeInterval($0)) } }
}

extension Int64 {
    /// The sum, or the largest number there is: sizes that a server made up must not end the app (#140).
    func addingCapped(_ other: Int64) -> Int64 {
        let (sum, overflow) = addingReportingOverflow(other)
        return overflow ? (other < 0 ? .min : .max) : sum
    }
}

extension FileHandle {
    /// The end of a file that was written whole. Some disks say only here that the data did not fit (a full
    /// or over-quota share), and a move deletes the original next, so the answer must not be lost (#128).
    func finishWriting() throws {
        var info = statfs()
        if fstatfs(fileDescriptor, &info) == 0, info.f_flags & UInt32(MNT_LOCAL) == 0, fsync(fileDescriptor) != 0 {
            let code = errno
            // Not every file system can do it; that says nothing about the data.
            if ![ENOTSUP, EINVAL, ENOSYS, ENOTTY].contains(code) { throw NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }
        }
        try close()
    }
}

struct RemoteEntry: Sendable {
    let name: String
    /// The `ls -l` line the server sends along; owner and group names come from it.
    let longName: String
    var attributes: RemoteAttributes

    /// The entry as what its link points to (a link to a folder opens like a folder); it stays a link.
    func showingTarget(_ target: RemoteAttributes) -> RemoteEntry {
        var shown = self
        shown.attributes = target
        shown.attributes.wasLink = true
        return shown
    }
}

enum RemoteError: LocalizedError {
    case status(UInt32, String)
    case connection(String)
    case unexpected(String)

    var errorDescription: String? {
        switch self {
        case .status(let code, let message):
            switch code {
            case 2: return message.isEmpty || message == "No such file" ? String(localized: "No such file or folder.")
                : String(localized: "No such file or folder. (\(message))", comment: "%@ is the server's own message")
            case 3: return String(localized: "Permission denied on the server.")
            case 8: return String(localized: "The server does not support this operation.")
            default: return message.isEmpty ? String(localized: "The server reported error \(code).", comment: "SFTP status code") : message
            }
        case .connection(let message): return message
        case .unexpected(let message): return String(localized: "Unexpected answer from the server: \(message)", comment: "%@ is a technical detail")
        }
    }

    var isNoSuchFile: Bool { if case .status(2, _) = self { return true } else { return false } }
}

enum SearchListing {
    /// The most a search reads of one folder. A server that lists more is a folder the search
    /// leaves out (it is reported as skipped), not memory without a limit.
    static let maxEntries = 200_000
    /// The same for FTP, which hands the listing over as text.
    static let maxBytes = 64 << 20

    static func tooMany() -> RemoteError {
        .unexpected(String(localized: "the folder is too big to read in full", comment: "Search on a server: a folder with too many items, or a listing too long, to read"))
    }
}

/// What a file browser needs from a server, whatever the protocol.
protocol RemoteClient: AnyObject, Sendable, ReplaceStore {
    func list(_ path: String) throws -> [RemoteEntry]
    func stat(_ path: String) throws -> RemoteAttributes
    /// Like stat, but a link answers as itself. Where there are no links it is stat.
    func lstat(_ path: String) throws -> RemoteAttributes
    /// The path with every link in it resolved. Where there are no links it is the path itself.
    func realPath(_ path: String) throws -> String
    /// Whether the name is taken. False only when the server says that there is no such item; a
    /// connection that dropped or a refusal throws, since "it is not there" would let a transfer
    /// write over it (#63).
    func isPresent(_ path: String) throws -> Bool
    func makeDirectory(_ path: String) throws
    func createEmptyFile(_ path: String) throws
    func removeRecursively(_ path: String) throws
    /// The same, with `step` called with a name right before each item goes (a folder before its content).
    /// What `step` throws ends the delete there. A phone deletes a folder in one go: one step for all of it.
    func removeRecursively(_ path: String, step: (String) throws -> Void) throws
    /// How many steps `removeRecursively` will take. Nil when it cannot be told or takes too long to find out.
    /// Throws only what `check` throws; it is called between two requests.
    func removalSteps(_ path: String, check: () throws -> Void) throws -> Int?
    /// Removes a folder only when nothing at all is in it (not even a name that list() leaves out); throws otherwise.
    func removeEmptyDirectory(_ path: String) throws
    func rename(_ from: String, to: String) throws
    func setPermissions(_ path: String, _ mode: UInt32) throws
    /// Throws where the protocol cannot do it or the account may not.
    func setOwner(_ path: String, uid: UInt32, gid: UInt32) throws
    /// `progress` gets the bytes done so far and returns false to stop.
    func download(_ remote: String, to local: URL, progress: (Int64) -> Bool) throws
    func upload(_ local: URL, to remote: String, mode: UInt32, progress: (Int64) -> Bool) throws
    /// False where Unix permissions mean nothing (S3).
    var hasPermissions: Bool { get }
    /// False where the size of a file is only what a database remembers of it (phones).
    var sizesAreExact: Bool { get }
}

extension RemoteClient {
    var sizesAreExact: Bool { true }
    func removeRecursively(_ path: String, step: (String) throws -> Void) throws {
        try step((path as NSString).lastPathComponent)
        try removeRecursively(path)
    }
    func removalSteps(_ path: String, check: () throws -> Void) throws -> Int? { 1 }

    /// Counts by listing every folder. Some FTP servers show a link as the folder it points to, and that can
    /// lead round in a circle, so the counting gives up after a while; the delete itself never enters a link.
    func countByListing(_ path: String, check: () throws -> Void) throws -> Int? {
        let end = Date().addingTimeInterval(15)
        func count(_ folder: String, depth: Int) throws -> Int? {
            try check()
            guard depth < 100, Date() < end, let entries = try? list(folder) else { return nil }
            var total = 0
            for entry in entries where entry.name != "." && entry.name != ".." {
                total += 1
                guard entry.attributes.isRealFolder else { continue }
                guard let inside = try count((folder as NSString).appendingPathComponent(entry.name), depth: depth + 1) else { return nil }
                total += inside
            }
            return total
        }
        try check()
        guard let item = try? lstat(path) else { return nil }
        return item.isRealFolder ? try count(path, depth: 0).map { $0 + 1 } : 1
    }
    func lstat(_ path: String) throws -> RemoteAttributes { try stat(path) }
    func isPresent(_ path: String) throws -> Bool {
        do { _ = try lstat(path); return true } catch let error as RemoteError where error.isNoSuchFile { return false }
    }
    func setOwner(_ path: String, uid: UInt32, gid: UInt32) throws { throw RemoteError.status(8, "") }
    /// The path with every link in it resolved. Where there are no links it is the path itself.
    func realPath(_ path: String) throws -> String { path }
}

extension SFTPClient: RemoteClient {
    var hasPermissions: Bool { true }
}

/// The live client for any server address (sftp://, s3:// or ftp://).
enum RemoteSessions {
    /// Told of every client that is handed out. Set once, at the start.
    nonisolated(unsafe) static var onClient: (@Sendable (URL, RemoteClient) -> Void)?

    static func client(for url: URL) throws -> RemoteClient {
        let client = try session(for: url)
        onClient?(url, client)
        return client
    }

    private static func session(for url: URL) throws -> RemoteClient {
        switch url.scheme?.lowercased() {
        case "sftp": return try SFTPSessions.shared.client(for: url)
        case "s3": return try S3Sessions.shared.client(for: url)
        case "ftp": return try FTPSessions.shared.client(for: url)
        case "mtp": return try MTPSessions.shared.client(for: url)
        default: throw RemoteError.connection(String(localized: "Not a server address: \(url.absoluteString)"))
        }
    }
}
