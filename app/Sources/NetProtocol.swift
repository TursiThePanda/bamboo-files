import Foundation

enum NetProtocol: String, Codable, CaseIterable, Identifiable {
    case smb, nfs, webdav, sftp, ftp, s3
    var id: String { rawValue }
    var title: String {
        switch self {
        case .webdav: return "WebDAV"
        case .s3: return "S3"
        default: return rawValue.uppercased()
        }
    }
    /// URL scheme NetFS expects. WebDAV goes over HTTPS unless the server asks for plain HTTP.
    var scheme: String { scheme(plainHTTP: false) }
    func scheme(plainHTTP: Bool) -> String { self == .webdav ? (plainHTTP ? "http" : "https") : rawValue }
    var isSupported: Bool { true }
    /// Mounted as a disk by macOS (SMB, NFS, WebDAV); SFTP and S3 are browsed by Bamboo itself.
    var isMounted: Bool { self == .smb || self == .nfs || self == .webdav }
    /// Browsed by Bamboo's own client (SFTP, FTP, S3) instead of being mounted.
    var isBrowsed: Bool { !isMounted }
    var symbol: String {
        switch self {
        case .webdav: return "globe"
        case .s3: return "cloud"
        default: return "server.rack"
        }
    }
    var shareLabel: String {
        switch self {
        // Its own key: "Share" alone is the verb of the share button, a different word in every
        // other language.
        case .smb: return String(localized: "share.smb.field", defaultValue: "Share", comment: "Noun: the name of an SMB share (shared folder) on a server; label of a text field")
        case .nfs: return String(localized: "Export path", comment: "NFS exported path field")
        case .webdav: return String(localized: "Path")
        case .sftp, .ftp: return String(localized: "Folder")
        case .s3: return String(localized: "Bucket", comment: "S3 bucket")
        }
    }
}

extension NetProtocol {
    /// An address typed or pasted for WebDAV: http:// and webdav:// (Apple's name for plain http) ask for
    /// plain HTTP; https:// and davs:// do not.
    static func isPlainWebDAV(scheme: String) -> Bool {
        ["http", "webdav"].contains(scheme.lowercased())
    }
}

extension NetProtocol {
    /// A WebDAV server with no user name is opened as a guest: without the guest key NetFS fails
    /// with -6600 on a server that needs no login. SMB and NFS are left as they were.
    static func usesGuest(_ proto: NetProtocol, user: String?) -> Bool {
        proto == .webdav && (user ?? "").isEmpty
    }
    /// ENODEV is what a guest mount gets from a WebDAV server that wants a login.
    static func guestNeedsLogin(_ proto: NetProtocol, guest: Bool, code: Int32) -> Bool {
        proto == .webdav && guest && code == 19
    }
}
