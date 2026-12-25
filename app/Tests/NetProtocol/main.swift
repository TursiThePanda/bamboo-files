import Foundation

// Run with scripts/test.sh. WebDAV over https by default, over http only when asked.

nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

check(NetProtocol.webdav.scheme == "https", "WebDAV: https by default")
check(NetProtocol.webdav.scheme(plainHTTP: false) == "https", "WebDAV: plainHTTP off is https")
check(NetProtocol.webdav.scheme(plainHTTP: true) == "http", "WebDAV: plainHTTP on is http")
for p in NetProtocol.allCases where p != .webdav {
    check(p.scheme(plainHTTP: true) == p.rawValue && p.scheme == p.rawValue, "\(p.rawValue): scheme ignores plainHTTP")
}
check(NetProtocol.isPlainWebDAV(scheme: "http"), "prefill: http is plain")
check(NetProtocol.isPlainWebDAV(scheme: "webdav"), "prefill: webdav is plain")
check(NetProtocol.isPlainWebDAV(scheme: "HTTP"), "prefill: scheme is case-insensitive")
check(!NetProtocol.isPlainWebDAV(scheme: "https"), "prefill: https is not plain")
check(!NetProtocol.isPlainWebDAV(scheme: "davs"), "prefill: davs is not plain")

// A whole address in the Server field (#21).
func parts(_ text: String, _ current: NetProtocol = .smb) -> NetProtocol.Parts? { NetProtocol.split(text, current: current) }
check(parts("nas.local") == nil, "split: a bare name is only a name")
check(parts("nas.local:2222", .sftp) == nil, "split: a name with a port too")
check(parts("smb://anna@nas.local/photos/2026") == .init(proto: .smb, host: "nas.local", share: "photos/2026", user: "anna"), "split: smb with user and share")
check(parts(#"\\nas\photos\2026"#, .sftp) == .init(proto: .smb, host: "nas", share: "photos/2026"), "split: a Windows path")
check(parts("nfs://nas/export/media") == .init(proto: .nfs, host: "nas", share: "/export/media"), "split: nfs keeps the leading slash")
check(parts("sftp://pi:2222/home") == .init(proto: .sftp, host: "pi:2222", share: "home"), "split: port")
check(parts("ftps://files.example/pub") == .init(proto: .ftp, ftpTLS: true, host: "files.example", share: "pub"), "split: ftps")
check(parts("https://cloud.example/dav") == .init(proto: .webdav, host: "cloud.example", share: "dav"), "split: https is WebDAV")
check(parts("http://cloud.example/dav")?.webdavPlainHTTP == true, "split: http is plain WebDAV")
check(parts("https://minio.example:9000/bucket", .s3) == .init(proto: .s3, host: "minio.example:9000", share: "bucket"), "split: https stays S3 when S3 is chosen")
check(parts("http://minio.example", .s3)?.plainHTTP == true, "split: http with S3 chosen is plain S3")
check(parts("nas/photos", .sftp) == .init(proto: .sftp, host: "nas", share: "photos"), "split: name and folder keep the protocol")
check(parts("mailto:anna@example.com") == nil && parts("gopher://x/y") == nil, "split: other addresses are left alone")

// Guest is the second try: first as before, then once more on -6600.
check(NetProtocol.retryAsGuest(.webdav, user: nil, wasGuest: false, code: -6600), "retry: WebDAV without a user name on -6600")
check(NetProtocol.retryAsGuest(.webdav, user: "", wasGuest: false, code: -6600), "retry: empty user name too")
check(!NetProtocol.retryAsGuest(.webdav, user: "anna", wasGuest: false, code: -6600), "retry: not with a user name")
check(!NetProtocol.retryAsGuest(.webdav, user: nil, wasGuest: true, code: -6600), "retry: only once")
check(!NetProtocol.retryAsGuest(.webdav, user: nil, wasGuest: false, code: 80), "retry: not on other codes")
for p in NetProtocol.allCases where p != .webdav {
    check(!NetProtocol.retryAsGuest(p, user: nil, wasGuest: false, code: -6600), "retry: \(p.rawValue) unchanged")
    check(!NetProtocol.guestNeedsLogin(p, guest: true, code: 19), "code 19: \(p.rawValue) unchanged")
}
check(NetProtocol.guestNeedsLogin(.webdav, guest: true, code: 19), "code 19: WebDAV guest wants a login")
check(!NetProtocol.guestNeedsLogin(.webdav, guest: false, code: 19), "code 19: WebDAV with a user is not the guest case")
check(!NetProtocol.guestNeedsLogin(.webdav, guest: true, code: 80), "code 80 is not the guest case")

// Address and scheme of a saved server.
func url(_ p: NetProtocol, _ plain: Bool?, host: String = "nas.lan:8080", share: String = "dav") -> URL? {
    NetProtocol.address(proto: p, webdavPlainHTTP: plain, user: "", host: host, share: share)
}
check(url(.webdav, nil)?.absoluteString == "https://nas.lan:8080/dav", "url: WebDAV default is https")
check(url(.webdav, false)?.absoluteString == "https://nas.lan:8080/dav", "url: WebDAV off is https")
check(url(.webdav, true)?.absoluteString == "http://nas.lan:8080/dav", "url: WebDAV plain is http")
check(url(.smb, true, share: "pub")?.absoluteString == "smb://nas.lan:8080/pub", "url: SMB ignores the switch")

// Saved records. Builds before 0.9.2 could leave plainHTTP on a WebDAV server (S3 switched to WebDAV): still https.
struct Saved: Codable { var proto: NetProtocol; var plainHTTP: Bool?; var webdavPlainHTTP: Bool? }
func saved(_ json: String) -> Saved? { try? JSONDecoder().decode(Saved.self, from: Data(json.utf8)) }
let old = saved(#"{"proto":"webdav"}"#)
check(old != nil && NetProtocol.scheme(old!.proto, webdavPlainHTTP: old!.webdavPlainHTTP) == "https", "saved: record without the fields is https")
let stale = saved(#"{"proto":"webdav","plainHTTP":true}"#)
check(stale != nil && NetProtocol.scheme(stale!.proto, webdavPlainHTTP: stale!.webdavPlainHTTP) == "https", "saved: old {webdav, plainHTTP: true} stays https")
let fresh = saved(#"{"proto":"webdav","webdavPlainHTTP":true}"#)
check(fresh != nil && NetProtocol.scheme(fresh!.proto, webdavPlainHTTP: fresh!.webdavPlainHTTP) == "http", "saved: webdavPlainHTTP is http")

// A volume mounted from a server.
let https = url(.webdav, nil), http = url(.webdav, true)
func m(_ p: NetProtocol, _ mine: URL?, _ share: String, _ remote: String) -> Bool {
    NetProtocol.volumeMatches(proto: p, mine: mine, share: share, remote: URL(string: remote))
}
check(m(.webdav, https, "dav", "https://nas.lan/dav/"), "matches: https volume, https server (port-less remote, slash at the end as macOS says it)")
check(!m(.webdav, https, "dav", "https://nas.lan/dav/sub"), "matches: a folder inside the one of the server is another volume")
check(!m(.webdav, https, "dav", "https://nas.lan/dav-raw/"), "matches: WebDAV, a longer name is another folder (#68)")
let nfs = url(.nfs, nil, host: "nas.lan", share: "/volume1/photo")
check(m(.nfs, nfs, "/volume1/photo", "nfs://nas.lan/volume1/photo"), "matches: NFS export")
check(!m(.nfs, nfs, "/volume1/photo", "nfs://nas.lan/volume1/photo-raw"), "matches: NFS, a longer name is another export (#68)")
check([80, 13, 1, -5045, -5046, -5999, -6600].allSatisfy(NetProtocol.isLoginRefusal), "login: refusals are told from other errors (#67)")
check(![2, 60, 61, 64, 65, 19, -6602, 0].contains(where: NetProtocol.isLoginRefusal), "login: a server that cannot be reached is not a refusal")
check(m(.webdav, http, "dav", "http://NAS.lan/dav"), "matches: http volume, http server")
check(!m(.webdav, https, "dav", "http://nas.lan/dav"), "matches: http volume is not an https server")
check(!m(.webdav, http, "dav", "https://nas.lan/dav"), "matches: https volume is not an http server")
check(!m(.webdav, http, "dav", "http://other.lan/dav"), "matches: other host")
check(!m(.webdav, http, "dav", "http://nas.lan/elsewhere"), "matches: other path")
check(m(.smb, url(.smb, nil, host: "nas.lan", share: "pub"), "pub", "smb://nas.lan/Pub"), "matches: SMB share")
check(!m(.smb, url(.smb, nil, host: "nas.lan", share: "pub"), "pub", "smb://nas.lan/other"), "matches: other SMB share")
check(!NetProtocol.volumeMatches(proto: .webdav, mine: https, share: "dav", remote: nil), "matches: no volume address")

// The same from the mount table, for a volume that does not answer (#101).
func from(_ type: String, _ text: String) -> URL? { NetProtocol.mountSource(type: type, from: text) }
let smbServer = url(.smb, nil, host: "nas.lan", share: "pub")
check(NetProtocol.volumeMatches(proto: .smb, mine: smbServer, share: "pub", remote: from("smbfs", "//david@nas.lan/pub")), "mount table: an SMB share with a user name is the saved server's")
check(NetProtocol.volumeMatches(proto: .smb, mine: smbServer, share: "pub", remote: from("smbfs", "//GUEST:@NAS.lan/Pub")), "mount table: guest and capitals")
check(!NetProtocol.volumeMatches(proto: .smb, mine: smbServer, share: "pub", remote: from("smbfs", "//david@nas.lan/other")), "mount table: another share is not")
check(!NetProtocol.volumeMatches(proto: .smb, mine: smbServer, share: "pub", remote: from("smbfs", "//david@other.lan/pub")), "mount table: another host is not")
check(from("smbfs", "//david@nas.lan/My%20Files")?.path == "/My Files", "mount table: a space in the share's name")
check(NetProtocol.volumeMatches(proto: .nfs, mine: nfs, share: "/volume1/photo", remote: from("nfs", "nas.lan:/volume1/photo")), "mount table: an NFS export")
check(NetProtocol.volumeMatches(proto: .webdav, mine: https, share: "dav", remote: from("webdav", "https://nas.lan/dav/")), "mount table: a WebDAV folder")
check(from("apfs", "/dev/disk3s1") == nil && from("smbfs", "odd") == nil && from("nfs", "nocolon") == nil, "mount table: a disk, and text that is no address, give none")

// Naming a folder when several saved servers share one endpoint.
func sn(_ c: [(String, String)], _ path: String) -> String? {
    NetProtocol.serverName(candidates: c.map { (name: $0.0, path: $0.1) }, path: path, fallback: "host")
}
check(sn([("Only", "/x")], "/other") == "Only", "name: a single server is named whatever the path")
check(sn([("A", "/a"), ("B", "/b")], "/b/sub/dir") == "B", "name: the bucket the path is in")
check(sn([("A", "/a"), ("B", "/b")], "/b") == "B", "name: the bucket itself")
check(sn([("Top", "/"), ("Deep", "/data/x")], "/data/x/y") == "Deep", "name: the longest prefix wins")
check(sn([("Top", "/"), ("Deep", "/data/x")], "/data/xyz") == "Top", "name: prefix only by whole folders")
check(sn([("A", "/a"), ("B", "/b")], "/c") == "host", "name: no server contains the path")
check(sn([("A", "/~"), ("B", "/srv")], "/home/me") == "host", "name: not clear (home) is the host")
check(sn([("A", "/a"), ("A2", "/a")], "/a/x") == "host", "name: equal paths are not clear")
check(sn([], "/a") == "host", "name: none is the host")

// The main folder of a server, which is called by the server's name.
check(NetProtocol.isServerRoot(scheme: "ftp", path: "/", saved: false), "root: / is the root")
check(NetProtocol.isServerRoot(scheme: "ftp", path: "", saved: true), "root: an empty path is the root")
check(NetProtocol.isServerRoot(scheme: "sftp", path: "/~", saved: true), "root: /~ of a saved SFTP server")
check(NetProtocol.isServerRoot(scheme: "SFTP", path: "/~", saved: true), "root: the scheme is case-insensitive")
check(!NetProtocol.isServerRoot(scheme: "sftp", path: "/~", saved: false), "root: /~ of an unsaved address is not")
check(!NetProtocol.isServerRoot(scheme: "sftp", path: "/~/docs", saved: true), "root: a subfolder of the home is not")
check(!NetProtocol.isServerRoot(scheme: "ftp", path: "/~", saved: true), "root: /~ is the home only for SFTP")
check(!NetProtocol.isServerRoot(scheme: "sftp", path: "/srv", saved: true), "root: another folder is not")

print(failures == 0 ? "ALL OK" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
