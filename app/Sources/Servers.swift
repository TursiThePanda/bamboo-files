import AppKit
import Combine
import NetFS
import Network
import Security

/// A saved network connection.
struct Server: Identifiable, Codable, Hashable, ServerGrouped {
    var id = UUID()
    var name: String
    var proto: NetProtocol = .smb
    var host: String
    /// SMB: the share name. NFS: the exported path. May contain a sub-folder after the share.
    var share: String
    var user: String = ""
    /// Mount when Bamboo starts and again after sleep or a network change.
    var autoMount = true
    /// S3: the signing region (empty: us-east-1, which MinIO, RustFS and Garage accept by default).
    var region: String?
    /// S3: talk plain http (a test server on the LAN without TLS). nil: https.
    var plainHTTP: Bool?
    /// WebDAV: talk plain http. A separate field on purpose: builds before 0.9.2 could leave `plainHTTP`
    /// set on a WebDAV server (S3 switched to WebDAV), where it did nothing; it must not turn http on now.
    var webdavPlainHTTP: Bool?
    /// FTP: plain, explicit TLS or implicit TLS.
    var ftpSecurity: FTPSecurity?
    /// FTP with TLS: accept a certificate macOS does not trust (self-signed on a home device).
    var trustAnyCertificate: Bool?
    /// With trustAnyCertificate: the SHA-256 of the certificate accepted at the first connection.
    /// Only that certificate is accepted after it.
    var certificateSHA256: String?
    /// S3: the storage class new files get. nil: the server's own default (#29).
    var storageClass: String?
    /// Name of an SF Symbol shown instead of the protocol's. nil: the protocol's symbol.
    /// This and the next two are optional so servers saved by an older build decode unchanged.
    var icon: String?
    /// Index into the icon colour palette (ServerAppearance.colorCount colours). nil: default.
    var iconColor: Int?
    /// The ServerGroup it belongs to. nil: not in a group. The order of servers is the order of `servers`.
    var groupID: UUID?

    /// The scheme of `url`: http only for a WebDAV server saved with plain HTTP.
    var scheme: String { NetProtocol.scheme(proto, webdavPlainHTTP: webdavPlainHTTP) }

    var url: URL? { NetProtocol.address(proto: proto, webdavPlainHTTP: webdavPlainHTTP, user: user, host: host, share: share) }

    /// A Bonjour-announced name ("NAS" or "NAS.local") refers to this server.
    func isHost(_ announced: String) -> Bool {
        let bare = host.split(separator: ":").first.map(String.init)?.lowercased() ?? ""
        let name = announced.lowercased()
        return bare == name || bare == name + ".local" || bare == name.replacingOccurrences(of: " ", with: "-") + ".local"
    }

    /// The address Bamboo browses itself (SFTP and S3); nil for mounted servers.
    var remoteTarget: RemoteTarget? { proto.isBrowsed ? url.flatMap(RemoteTarget.init) : nil }
    var ftpConfig: FTPConfig {
        FTPConfig(security: ftpSecurity ?? .plain, trustAnyCertificate: trustAnyCertificate ?? false,
                  pinnedCertificate: certificateSHA256, serverID: id)
    }
    var s3Config: S3Config {
        let r = (region ?? "").trimmingCharacters(in: .whitespaces)
        return S3Config(region: r.isEmpty ? "us-east-1" : r, secure: !(plainHTTP ?? false), storageClass: storageClass ?? "", serverID: id)
    }

    var displayAddress: String { url?.absoluteString ?? "\(proto.rawValue)://\(host)/\(share)" }

    /// True when `other` reaches the same server with the same login: only the look or the name changed.
    /// Then the live connection and a typed password are kept; otherwise they are dropped.
    func sameConnection(as other: Server) -> Bool {
        proto == other.proto && host == other.host && user == other.user && ftpSecurity == other.ftpSecurity
            && trustAnyCertificate == other.trustAnyCertificate && plainHTTP == other.plainHTTP && webdavPlainHTTP == other.webdavPlainHTTP && region == other.region && storageClass == other.storageClass
    }

    /// True when a mounted volume came from this server and share.
    func matches(_ remote: URL?) -> Bool {
        NetProtocol.volumeMatches(proto: proto, mine: url, share: share, remote: remote)
    }
}

extension ServerGroupStore {
    static let shared = ServerGroupStore { SavedListAlert.askStartOver(.serverGroups) }
}

enum ServerState: Equatable {
    case disconnected
    case connecting
    case mounted(URL)
    case failed(String)

    var mountURL: URL? { if case .mounted(let url) = self { return url } else { return nil } }
}

/// Saved servers, their live state, and mounting.
@MainActor
final class ServerStore: ObservableObject {
    static let shared = ServerStore()
    private let key = "servers"

    @Published var servers: [Server] { didSet { writer.save(servers) } }
    @Published private(set) var states: [UUID: ServerState] = [:]
    /// Servers the user disconnected in Bamboo: the keeper leaves them alone until the next manual connect.
    private var paused: Set<UUID> = []
    /// Servers that refused the login: not tried again by the keeper, since many servers lock the
    /// account or block the address after a few wrong passwords (#67). Until they are connected by hand or edited.
    private var refused: Set<UUID> = []

    private let writer: SavedList.Writer<Server>

    private init() {
        let loaded = SavedList.load(Server.self, key: key)
        var saved = loaded ?? []
        // Up to 0.9.3 one storage class was set for all S3 servers (#29). Each takes it over, once.
        let old = "s3StorageClass"
        if let cls = UserDefaults.standard.string(forKey: old), !saved.isEmpty {
            for i in saved.indices where saved[i].proto == .s3 && saved[i].storageClass == nil && cls != "STANDARD" { saved[i].storageClass = cls }
        }
        writer = SavedList.Writer(key: key, base: loaded ?? []) { SavedListAlert.askStartOver(.servers) }
        servers = saved
        if loaded != nil, UserDefaults.standard.string(forKey: old) != nil {
            // didSet does not run in init. The writer knows the list as it was loaded, or it would see no change.
            writer.save(saved)
            UserDefaults.standard.removeObject(forKey: old)
        }
        for server in servers { registerRemote(server) }
        // A saved FTP server whose password is missing or refused asks for it, once, on the main thread.
        FTPSessions.shared.setPasswordAsker { target, wrong, remember in
            let ask = { MainActor.assumeIsolated { Askpass.askFTPPassword(target: target, wrong: wrong, remember: remember) } }
            return Thread.isMainThread ? ask() : DispatchQueue.main.sync(execute: ask)
        }
    }

    /// The password dialog finds a saved server's Keychain entry through this.
    /// `reset: false`: the live connection and a typed password stay (see `Server.sameConnection`).
    private func registerRemote(_ server: Server, reset: Bool = true) {
        guard let target = server.remoteTarget else { return }
        switch server.proto {
        case .s3: S3Sessions.shared.register(target, config: server.s3Config, reset: reset)
        case .ftp: FTPSessions.shared.register(target, config: server.ftpConfig, reset: reset)
        default: SFTPSessions.shared.register(target, serverID: server.id)
        }
    }

    func state(_ server: Server) -> ServerState { states[server.id] ?? .disconnected }

    /// `isConnected`: a new server that has just connected keeps that connection.
    func add(_ server: Server, password: String?, isConnected: Bool = false) {
        var keepConnection = isConnected
        var server = server
        if let pin = unsavedPins.removeValue(forKey: server.id) { server.certificateSHA256 = pin }
        if let i = servers.firstIndex(where: { $0.id == server.id }) {
            // A saved password belongs to the host and protocol it was given for: with either
            // changed and no new password typed, the old one must not go to the new place.
            let old = servers[i]
            if (old.host != server.host || old.proto != server.proto || old.user != server.user
                || old.scheme != server.scheme), password?.isEmpty != false {
                Keychain.delete(server.id)
            }
            keepConnection = old.sameConnection(as: server) && password?.isEmpty != false
            servers[i] = server
            refused.remove(server.id)
        } else {
            servers.append(server)
        }
        if let password, !password.isEmpty, !Keychain.set(password, for: server.id) {
            Alerts.error(String(localized: "The password of \(server.name) could not be saved", comment: "%@ is a server name"),
                         detail: String(localized: "The Keychain refused it. It may be locked, or access was denied."))
        }
        registerRemote(server, reset: !keepConnection)
    }

    /// What to call the server a URL points at in a question or a name: the name the person gave it
    /// ("Trial FTP"), else the host of the address. nil for an address without a host.
    func displayName(for url: URL) -> String? {
        if let target = RemoteTarget(url) {
            let same = servers.filter { $0.remoteTarget == target }
            return NetProtocol.serverName(candidates: same.map { (name: $0.name, path: $0.url?.path ?? "/") }, path: url.path, fallback: url.host)
        }
        return url.host
    }

    /// The name a tab, the window title or the search field shows for a folder: the root of a saved
    /// server is the name the person gave it (as in the path bar); any other folder its own name.
    func title(for url: URL) -> String {
        let saved = RemoteTarget(url).map { target in servers.contains { $0.remoteTarget == target } } ?? false
        if url.isRemote, !url.isMTP, NetProtocol.isServerRoot(scheme: url.scheme, path: url.path, saved: saved),
           let name = displayName(for: url) { return name }
        // BAM-150: a local folder's name comes from memory, never from the disk while drawing.
        return url.isFileURL ? LocalNames.shared.title(for: url) : url.displayName
    }

    /// Removing a server also deletes its saved password, which cannot be undone: ask first.
    func confirmRemove(_ server: Server) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Remove the server “\(server.name)”?", comment: "%@ is a server name")
        alert.informativeText = String(localized: "Its saved password is deleted from the Keychain too. Files on the server are not touched.")
        alert.addButton(withTitle: String(localized: "Remove"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        // The same question as a delete for good: Return and Escape cancel, Remove has no key.
        guard DestructiveAsk.confirm(alert) else { return }
        remove(server)
    }

    /// Deleting a group: an empty one goes at once; for one with servers ask first. The servers stay, out of the group.
    /// Used by Settings > Servers and the sidebar's menu.
    func confirmRemove(_ group: ServerGroup, groups: ServerGroupStore = .shared) {
        if servers.contains(where: { $0.groupID == group.id }) {
            let alert = NSAlert()
            alert.messageText = String(localized: "Delete the group “\(group.name)”?", comment: "%@ is a group name")
            alert.informativeText = String(localized: "The servers in it are not deleted; they move out of the group.")
            alert.addButton(withTitle: String(localized: "Delete Group"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            // Return and Escape cancel; Delete Group has no key.
            guard DestructiveAsk.confirm(alert) else { return }
        }
        removeGroup(group.id, groups: groups)
    }

    /// Deletes a group; its servers stay, ungrouped and in the same place.
    func removeGroup(_ id: UUID, groups: ServerGroupStore = .shared) {
        ServerAppearance.ungroup(&servers, group: id)
        groups.remove(id)
    }

    /// Reorders the saved servers (Settings > Servers); the sidebar shows them in this order.
    func move(from source: IndexSet, to destination: Int) {
        ServerAppearance.move(&servers, from: source, to: destination)
    }

    /// Reorders the servers inside one group (nil: the ungrouped ones); the others stay in place.
    func move(in group: UUID?, from source: IndexSet, to destination: Int) {
        ServerAppearance.moveWithin(&servers, group: group, from: source, to: destination)
    }

    /// Moves a server into a group (nil: out of any group), to the end of it.
    func assign(_ serverID: UUID, to group: UUID?) {
        ServerAppearance.assign(&servers, serverID, to: group)
    }

    func remove(_ server: Server) {
        // A browsed server's live connection (and the passwords it holds in memory) goes with it.
        if server.remoteTarget != nil { disconnect(server) }
        servers.removeAll { $0.id == server.id }
        states[server.id] = nil
        refused.remove(server.id)
        Keychain.delete(server.id)
        Keychain.delete(Askpass.pendingID(for: server.id))
    }

    /// Called whenever the set of mounted network volumes changes.
    func volumesChanged(_ volumes: [VolumesStore.Volume]) {
        for server in servers where server.proto.isMounted {
            // The share itself before one of a folder inside it.
            let mine = volumes.filter { server.matches($0.remoteURL) }
            if let vol = mine.min(by: { ($0.remoteURL?.path.count ?? 0) < ($1.remoteURL?.path.count ?? 0) }) {
                refused.remove(server.id)
                states[server.id] = .mounted(vol.url)
            } else if case .mounted = state(server) {
                states[server.id] = .disconnected
            }
        }
    }

    /// Mounts a server (or returns where it already is). `quiet` hides error dialogs (used by the keeper).
    @discardableResult
    func connect(_ server: Server, password: String? = nil, quiet: Bool = false) async -> URL? {
        if !quiet { paused.remove(server.id); refused.remove(server.id); mountedBefore = Set(MountTable.entries().keys) }
        if server.proto.isBrowsed { return await connectRemote(server, password: password, quiet: quiet) }
        // The mount table, not the mount point itself: a share whose server sleeps would block.
        if let url = state(server).mountURL, MountTable.isMountPoint(url.path) { return url }
        if case .connecting = state(server) { return nil }
        guard server.proto.isSupported, let url = server.url else {
            if !quiet { Alerts.error(String(localized: "\(server.proto.title) is not supported yet", comment: "%@ is a protocol name such as SMB"),
                                    detail: String(localized: "It comes in a later build of Bamboo.")) }
            return nil
        }
        states[server.id] = .connecting
        let pass = password ?? Keychain.get(server.id)
        let result = await NetMount.mount(url, user: server.user.isEmpty ? nil : server.user,
                                          password: pass, soft: server.proto == .smb, proto: server.proto)
        switch result {
        case .success(let mountURL):
            states[server.id] = .mounted(mountURL)
            VolumesStore.shared.refresh()
            return mountURL
        case .failure(var message, let loginRefused):
            // Only a password that was sent can lock an account; without one (the Keychain was not
            // open yet after a wake) the next try may well work.
            if loginRefused, pass != nil, server.autoMount, servers.contains(where: { $0.id == server.id }) {
                refused.insert(server.id)
                message += " " + String(localized: "Bamboo will not try again by itself until you connect or edit the server.")
            }
            states[server.id] = .failed(message)
            if !quiet, !Task.isCancelled { Alerts.error(String(localized: "Could not connect to \(server.name)", comment: "%@ is a server name"), detail: message) }
            return nil
        case .cancelled:
            states[server.id] = .disconnected
            return nil
        }
    }

    /// SFTP is not mounted: connecting starts the ssh session and finds the folder to open.
    private func connectRemote(_ server: Server, password: String?, quiet: Bool) async -> URL? {
        guard let target = server.remoteTarget, let url = server.url else { return nil }
        if server.proto == .sftp, case .mounted(let open) = state(server), SFTPSessions.shared.isConnected(target) { return open }
        if server.proto == .ftp, case .mounted(let open) = state(server), FTPSessions.shared.isConnected(target) { return open }
        if case .connecting = state(server) { return nil }
        // A password typed in the dialog but not remembered still has to reach ssh's question once.
        // It goes in for this one connection, also over a saved one, which comes back afterwards.
        if let password, !password.isEmpty {
            let saved = Keychain.get(server.id)
            if saved != password, Keychain.set(password, for: server.id) {
                oneTimePassword[server.id] = password
                Askpass.lendPassword(to: server.id, hadSaved: saved != nil)
                if let saved { replacedPassword[server.id] = saved }
            }
        }
        // A typed password is new: the connection and what was remembered of the old one go.
        registerRemote(server, reset: password?.isEmpty == false)
        FTPSessions.shared.allowPasswordQuestion(target)
        states[server.id] = .connecting
        let result: Result<URL, Error>? = try? await offMainBlocking {
            do {
                let client = try RemoteSessions.client(for: url)
                var path = url.path.isEmpty ? "/" : url.path
                if let sftp = client as? SFTPClient, path == "/~" || path.hasPrefix("/~/") { path = try sftp.realPath(".") + path.dropFirst(2) }
                _ = try client.stat(path)
                return .success(target.url(path: path))
            } catch {
                return .failure(error)
            }
        }
        // Only while the entry is still the typed one: a question during the connect may have saved another.
        if let typed = oneTimePassword.removeValue(forKey: server.id) {
            Askpass.endLoan(of: server.id)
            let saved = replacedPassword.removeValue(forKey: server.id)
            if Keychain.get(server.id) == typed {
                if let saved { Keychain.set(saved, for: server.id) } else { Keychain.delete(server.id) }
            }
        }
        switch result {
        case .success(let open):
            states[server.id] = .mounted(open)
            return open
        case .failure(let error):
            states[server.id] = .failed(error.localizedDescription)
            if !quiet, !Task.isCancelled { Alerts.error(String(localized: "Could not connect to \(server.name)", comment: "%@ is a server name"), error) }
            return nil
        case nil:
            states[server.id] = .disconnected
            return nil
        }
    }

    private var oneTimePassword: [UUID: String] = [:]
    /// Saved passwords set aside while a typed one is used once.
    private var replacedPassword: [UUID: String] = [:]

    func disconnect(_ server: Server) {
        if let target = server.remoteTarget {
            switch server.proto {
            case .s3: S3Sessions.shared.disconnect(target)
            case .ftp: FTPSessions.shared.disconnect(target)
            default: SFTPSessions.shared.disconnect(target)
            }
            states[server.id] = .disconnected
            return
        }
        paused.insert(server.id)
        if let url = state(server).mountURL { VolumesStore.shared.eject(url) }
    }

    /// The saved servers mounted here stay disconnected until they are connected by hand.
    func pause(mountedAt url: URL) {
        for server in servers where state(server).mountURL?.standardizedFileURL.path == url.standardizedFileURL.path { paused.insert(server.id) }
    }

    /// Mounts every auto-mount server that is not mounted. Used at launch, after wake and network changes.
    func mountMissing() {
        for server in servers where server.autoMount && !paused.contains(server.id) && !refused.contains(server.id) && server.proto.isMounted {
            switch state(server) {
            case .mounted, .connecting: continue
            default: Task { await connect(server, quiet: true) }
            }
        }
    }

    /// The certificate the person accepted for an FTPS server at its first connection.
    func pinCertificate(_ fingerprint: String, for id: UUID) {
        // A new server is saved after it has connected, with the certificate accepted on the way.
        guard let i = servers.firstIndex(where: { $0.id == id }) else { unsavedPins[id] = fingerprint; return }
        servers[i].certificateSHA256 = fingerprint
    }
    private var unsavedPins: [UUID: String] = [:]

    /// A connection that was given up with Cancel, or a new server that did not connect: nothing of it stays.
    /// `mounted`: where the server got connected although nobody waits for it any more.
    func abandon(_ server: Server, mounted: URL?) {
        guard !servers.contains(where: { $0.id == server.id }) else { return }
        if let mounted {
            if let target = server.remoteTarget {
                // The connection is shared with a saved server of the same address and login.
                if !servers.contains(where: { $0.remoteTarget == target }) { disconnect(server) }
            } else if !servers.contains(where: { state($0).mountURL == mounted }), !mountedBefore.contains(mounted.path) {
                VolumesStore.shared.eject(mounted)
            }
        }
        states[server.id] = nil
        unsavedPins[server.id] = nil
        Keychain.delete(server.id)
        Keychain.delete(Askpass.pendingID(for: server.id))
        // The attempt took over the place of a saved server with the same address and login.
        if let target = server.remoteTarget, let other = servers.first(where: { $0.remoteTarget == target }) { registerRemote(other) }
    }
    /// The mount points there were when the last connection by hand began.
    private var mountedBefore: Set<String> = []
}

enum MountResult {
    case success(URL)
    /// `loginRefused`: the server was reached and does not take this name and password.
    case failure(String, loginRefused: Bool = false)
    /// The person cancelled the login or the share picker: nothing to report.
    case cancelled
}

/// SMB and NFS mounting through Apple's NetFS (the same path as Finder's Connect to Server).
enum NetMount {
    static func mount(_ url: URL, user: String?, password: String?, soft: Bool, allowUI: Bool = false, proto: NetProtocol? = nil) async -> MountResult {
        let first = await mountOnce(url, user: user, password: password, soft: soft, allowUI: allowUI, proto: proto, guest: false)
        // A WebDAV server that needs no login: NetFS says -6600 unless told to mount as a guest.
        if case .retryAsGuest = first {
            let second = await mountOnce(url, user: user, password: password, soft: soft, allowUI: allowUI, proto: proto, guest: true)
            if case .done(let r) = second { return r }
            return .failure(describe(-6600), loginRefused: true)
        }
        if case .done(let r) = first { return r }
        return .failure(describe(-6600), loginRefused: true)
    }

    /// One NetFS call: its result, or the wish to try again as a guest.
    private enum Attempt {
        case done(MountResult)
        case retryAsGuest
    }

    private static func mountOnce(_ url: URL, user: String?, password: String?, soft: Bool, allowUI: Bool, proto: NetProtocol?, guest: Bool) async -> Attempt {
        await withCheckedContinuation { (raw: CheckedContinuation<Attempt, Never>) in
            let cont = ResumeOnce(raw)
            // No NetFS dialogs: Bamboo asks for credentials in its own sheet.
            // allowUI: macOS shows its own login and share picker (used for servers found on the network).
            let openOptions = NSMutableDictionary(dictionary: ["UIOption": allowUI ? "AllowUI" : "NoUI"])
            if guest { openOptions[kNetFSUseGuestKey] = true }
            let mountOptions = NSMutableDictionary()
            // A soft mount returns an error when the server is gone instead of hanging every app that touches it.
            if soft { mountOptions["SoftMount"] = true }
            var requestID: AsyncRequestID?
            let status = NetFSMountURLAsync(
                url as CFURL, nil, user as CFString?, password as CFString?,
                openOptions, mountOptions, &requestID, DispatchQueue.global()
            ) { code, _, mountpoints in
                if code == 0, let points = mountpoints as? [String], let first = points.first {
                    cont.resume(returning: .done(.success(URL(fileURLWithPath: first))))
                } else if code == 0 {
                    cont.resume(returning: .done(.failure(String(localized: "The server reported success but gave no mount point."))))
                } else {
                    cont.resume(returning: outcome(code, proto: proto, user: user, allowUI: allowUI, guest: guest))
                }
            }
            if status != 0 {
                cont.resume(returning: outcome(status, proto: proto, user: user, allowUI: allowUI, guest: guest))
            }
        }
    }

    private static func outcome(_ code: Int32, proto: NetProtocol?, user: String?, allowUI: Bool, guest: Bool) -> Attempt {
        if !allowUI, let proto, NetProtocol.retryAsGuest(proto, user: user, wasGuest: guest, code: code) { return .retryAsGuest }
        return .done(result(code, guestWebDAV: guest))
    }

    private static func result(_ code: Int32, guestWebDAV: Bool = false) -> MountResult {
        if isCancel(code) { return .cancelled }
        if NetProtocol.guestNeedsLogin(.webdav, guest: guestWebDAV, code: code) {
            return .failure(String(localized: "This server asks for a user name and password. Enter them and connect again. (\(code))", comment: "The number is an error code"), loginRefused: true)
        }
        return .failure(describe(code), loginRefused: NetProtocol.isLoginRefusal(code))
    }

    /// userCanceledErr and the NetFS "cancelled by user" code.
    static func isCancel(_ code: Int32) -> Bool { code == -128 || code == -6003 }

    static func describe(_ code: Int32) -> String {
        switch code {
        case EAUTH, EACCES, EPERM: return String(localized: "Wrong user name or password, or no access to this share. (\(code))", comment: "The number is an error code")
        case ENOENT: return String(localized: "The share does not exist on this server. (\(code))", comment: "The number is an error code")
        case EHOSTDOWN, EHOSTUNREACH, ETIMEDOUT, ECONNREFUSED, ENETUNREACH:
            return String(localized: "The server cannot be reached. Check the address and the network or VPN. (\(code))", comment: "The number is an error code")
        case -128, -6003: return String(localized: "Cancelled.")
        default:
            if code > 0, let text = strerror(code) { return String(cString: text) + " (\(code))" }
            return String(localized: "Error \(code)", comment: "The number is an error code")
        }
    }
}

/// Resumes a continuation at most once, whichever of NetFS's two error paths fires.
final class ResumeOnce<Value: Sendable>: @unchecked Sendable {
    private var cont: CheckedContinuation<Value, Never>?
    private let lock = NSLock()
    init(_ cont: CheckedContinuation<Value, Never>) { self.cont = cont }
    func resume(returning value: Value) {
        lock.lock()
        let c = cont
        cont = nil
        lock.unlock()
        c?.resume(returning: value)
    }
}

/// Keeps saved servers mounted: at launch, after wake, after network changes and once a minute.
@MainActor
final class MountKeeper {
    static let shared = MountKeeper()
    private let monitor = NWPathMonitor()
    private var timer: Timer?
    private var networkUp = true
    private var pending: DispatchWorkItem?

    func start() {
        monitor.pathUpdateHandler = { path in
            Task { @MainActor in
                let up = path.status == .satisfied
                MountKeeper.shared.networkUp = up
                if up { MountKeeper.shared.schedule(after: 3) }
            }
        }
        monitor.start(queue: .global())
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            // Give Wi-Fi a few seconds to come back after the lid opens.
            MainActor.assumeIsolated { MountKeeper.shared.schedule(after: 5) }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            MainActor.assumeIsolated { MountKeeper.shared.schedule(after: 0) }
        }
        schedule(after: 1)
    }

    private func schedule(after seconds: Double) {
        pending?.cancel()
        let work = DispatchWorkItem {
            MainActor.assumeIsolated {
                guard MountKeeper.shared.networkUp else { return }
                VolumesStore.shared.refresh { ServerStore.shared.mountMissing() }
            }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
}

/// Server passwords in the login Keychain.
enum Keychain {
    private static let service = AppIdentity.sub("server")

    /// False when the Keychain refused (locked, access denied); the old password then stays.
    @discardableResult
    static func set(_ password: String, for id: UUID) -> Bool {
        KeychainItem.store(Data(password.utf8), service: service, account: id.uuidString,
                           label: "Bamboo server password") == errSecSuccess
    }

    static func get(_ id: UUID) -> String? {
        KeychainItem.read(service: service, account: id.uuidString).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func delete(_ id: UUID) {
        KeychainItem.delete(service: service, account: id.uuidString)
    }
}
