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
    /// The scheme of a saved server. WebDAV reads only `webdavPlainHTTP` (a field no build before 0.9.2
    /// wrote), so an old record {webdav, plainHTTP: true} stays https; `plainHTTP` is S3's.
    static func scheme(_ proto: NetProtocol, webdavPlainHTTP: Bool?) -> String {
        proto.scheme(plainHTTP: webdavPlainHTTP ?? false)
    }

    /// The address of a saved server; nil when it cannot be built.
    static func address(proto: NetProtocol, webdavPlainHTTP: Bool?, user: String, host: String, share: String) -> URL? {
        var c = URLComponents()
        c.scheme = scheme(proto, webdavPlainHTTP: webdavPlainHTTP)
        if proto.isBrowsed, !user.isEmpty { c.user = user }
        // "host:port" is allowed in the server field.
        let parts = host.split(separator: ":", maxSplits: 1)
        c.host = parts.first.map(String.init) ?? host
        if parts.count == 2, let port = Int(parts[1]) { c.port = port }
        let path = share.hasPrefix("/") ? share : "/" + share
        // SFTP without a folder opens the account's home folder.
        c.path = proto == .sftp && share.isEmpty ? "/~" : path
        return c.url
    }

    /// A whole address typed or pasted into the Server field, or handed over by the path bar: its parts (#21).
    struct Parts: Equatable {
        var proto: NetProtocol
        var webdavPlainHTTP: Bool?
        /// S3 by an http address.
        var plainHTTP: Bool?
        var ftpTLS = false
        var host: String
        var share: String
        var user = ""
        var password = ""
    }

    /// Nil when it is a bare server name. `current`: the protocol chosen, which an address without a scheme
    /// keeps, and an https address too when it is S3's.
    static func split(_ address: String, current: NetProtocol) -> Parts? {
        var text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("\\\\") { text = "smb://" + text.dropFirst(2).replacingOccurrences(of: "\\", with: "/") }
        guard text.contains("://") else {
            // "nas.local/home"
            guard let slash = text.firstIndex(of: "/"), slash != text.startIndex else { return nil }
            return Parts(proto: current, host: String(text[..<slash]), share: String(text[text.index(after: slash)...]))
        }
        guard let c = URLComponents(string: text), let scheme = c.scheme?.lowercased(), let host = c.host, !host.isEmpty else { return nil }
        var parts = Parts(proto: .smb, host: c.port.map { "\(host):\($0)" } ?? host, share: String(c.path.drop { $0 == "/" }),
                          user: c.user ?? "", password: c.password ?? "")
        switch scheme {
        case "smb", "cifs": break
        case "nfs": parts.proto = .nfs; parts.share = c.path
        case "https", "http", "webdav", "davs":
            if current == .s3, scheme.hasPrefix("http") {
                parts.proto = .s3
                parts.plainHTTP = scheme == "http" ? true : nil
            } else {
                // webdav:// is Apple's name for http://, davs:// for https://.
                parts.proto = .webdav
                parts.webdavPlainHTTP = isPlainWebDAV(scheme: scheme) ? true : nil
            }
        case "sftp", "ssh": parts.proto = .sftp
        case "s3": parts.proto = .s3
        case "ftp": parts.proto = .ftp
        case "ftps": parts.proto = .ftp; parts.ftpTLS = true
        default: return nil
        }
        return parts
    }

    /// True when a mounted volume (its remote address) came from the server address `mine` with this share.
    static func volumeMatches(proto: NetProtocol, mine: URL?, share: String, remote: URL?) -> Bool {
        guard let remote, let mine, remote.scheme?.lowercased() == mine.scheme,
              remote.host?.lowercased() == mine.host?.lowercased() else { return false }
        // Whole folder names: "/volume1/photo" is not "/volume1/photo-raw" (#68). WebDAV mounts
        // the very folder that was asked for; of an SMB address only the share is mounted.
        func parts(_ path: String) -> [String] { path.split(separator: "/").map { $0.lowercased() } }
        if proto == .webdav { return parts(remote.path) == parts(mine.path) }
        // (What macOS says of an NFS mount was not tried, so a folder below the share counts there too.)
        return proto == .nfs ? parts(remote.path).starts(with: parts(share)) : parts(remote.path).first == parts(share).first
    }

    /// The address a network volume was mounted from, as macOS gives it for a volume that answers
    /// (smb://user@host/share), worked out from what the mount table says (file system type and
    /// "//user@host/share" or "host:/path"). For a volume that cannot be asked itself. Nil when the table
    /// does not say.
    static func mountSource(type: String, from: String) -> URL? {
        switch type {
        case "smbfs": return from.hasPrefix("//") ? URL(string: "smb:" + from) : nil
        case "afpfs": return from.hasPrefix("//") ? URL(string: "afp:" + from) : nil
        case "webdav": return URL(string: from).flatMap { $0.scheme == nil ? nil : $0 }
        case "nfs":
            guard let colon = from.firstIndex(of: ":"), from[from.index(after: colon)...].hasPrefix("/") else { return nil }
            var parts = URLComponents()
            parts.scheme = "nfs"
            parts.host = String(from[..<colon])
            parts.path = String(from[from.index(after: colon)...])
            return parts.url
        default: return nil
        }
    }

    /// NetFS says that the server was reached and does not take the login (wrong name or password, an
    /// account that is locked or may not in, a password that has to be changed first).
    static func isLoginRefusal(_ code: Int32) -> Bool {
        [EAUTH, EACCES, EPERM, -5045, -5046, -5999, -6600].contains(code)
    }

    /// True for the folder that is the "main folder" of a server, which is called by the server's name:
    /// the root, and the account's home "/~" of a saved SFTP server (an SFTP server saved without a
    /// folder opens there). Subfolders, and "/~" of an address that is not saved, are not.
    static func isServerRoot(scheme: String?, path: String, saved: Bool) -> Bool {
        if path.isEmpty || path == "/" { return true }
        return saved && path == "/~" && scheme?.lowercased() == NetProtocol.sftp.rawValue
    }

    /// The name to call a folder by when several saved servers share its protocol, host, port and user
    /// (two buckets on one endpoint, two folders on one SFTP host). `candidates` are those servers with
    /// the path of their address. One candidate: its name. Several: the one whose path is the longest
    /// whole-folder prefix of `path`. Not one clear winner (equal paths, or a "/~" home that no path
    /// is below): `fallback`, the host.
    static func serverName(candidates: [(name: String, path: String)], path: String, fallback: String?) -> String? {
        if candidates.count == 1 { return candidates[0].name }
        func parts(_ p: String) -> [Substring] { p.split(separator: "/") }
        let mine = parts(path)
        var best: [(name: String, path: String)] = [], bestLength = -1
        for c in candidates {
            let theirs = parts(c.path)
            guard theirs.count <= mine.count, Array(mine.prefix(theirs.count)) == theirs else { continue }
            if theirs.count > bestLength { best = [c]; bestLength = theirs.count } else if theirs.count == bestLength { best.append(c) }
        }
        return best.count == 1 ? best[0].name : fallback
    }

    /// A WebDAV server with no user name is first mounted as before (macOS may supply the login from its
    /// own keychain). Only when NetFS answers -6600 it is tried once more as a guest.
    static func retryAsGuest(_ proto: NetProtocol, user: String?, wasGuest: Bool, code: Int32) -> Bool {
        proto == .webdav && (user ?? "").isEmpty && !wasGuest && code == -6600
    }
    /// ENODEV is what a guest mount gets from a WebDAV server that wants a login.
    static func guestNeedsLogin(_ proto: NetProtocol, guest: Bool, code: Int32) -> Bool {
        proto == .webdav && guest && code == 19
    }
}
