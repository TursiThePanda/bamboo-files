import AppKit
import Combine
import Network

/// Servers announced on the local network over Bonjour, the way Finder's Network section finds them.
@MainActor
final class NetworkBrowser: ObservableObject {
    static let shared = NetworkBrowser()

    struct Host: Identifiable, Hashable {
        let name: String
        var protocols: Set<NetProtocol>
        var id: String { name }
        /// In the order a click tries them (connect): SMB, NFS, WebDAV, SFTP.
        var ordered: [NetProtocol] { NetProtocol.allCases.filter(protocols.contains) }
    }

    @Published private(set) var hosts: [Host] = []
    private var browsers: [NWBrowser] = []
    private var found: [String: Set<NetProtocol>] = [:]

    private let types: [(String, NetProtocol)] = [
        ("_smb._tcp", .smb), ("_nfs._tcp", .nfs), ("_webdav._tcp", .webdav), ("_webdavs._tcp", .webdav), ("_sftp-ssh._tcp", .sftp),
    ]

    /// Browsing makes macOS ask about the local network. Held back until the app's own first
    /// question (Full Disk Access) is answered, so a new user does not get both at once.
    var allowed = false

    func start() {
        guard allowed, browsers.isEmpty else { return }
        for (type, proto) in types {
            let browser = NWBrowser(for: .bonjour(type: type, domain: "local."), using: .tcp)
            browser.browseResultsChangedHandler = { results, _ in
                let names = results.compactMap { result -> String? in
                    if case .service(let name, _, _, _) = result.endpoint { return name }
                    return nil
                }
                Task { @MainActor in NetworkBrowser.shared.update(proto, names: Set(names)) }
            }
            browser.start(queue: .main)
            browsers.append(browser)
        }
    }

    private func update(_ proto: NetProtocol, names: Set<String>) {
        for (name, var set) in found {
            if !names.contains(name) { set.remove(proto) }
            found[name] = set.isEmpty ? nil : set
        }
        // This Mac announces itself too; leave it out like Finder does.
        let me = Foundation.Host.current().localizedName ?? ""
        for name in names where name != me { found[name, default: []].insert(proto) }
        hosts = found.map { Host(name: $0.key, protocols: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Connects the way Finder does: macOS asks for the login and lets the user pick a share.
    func connect(_ host: Host) async -> URL? {
        // The sidebar shows this one as the host's badge, so the two must not drift apart.
        let proto = host.ordered.first ?? .sftp
        if proto == .sftp {
            // ssh needs the computer's host name, which Bonjour gives when the service is resolved.
            // It cannot be guessed from the shown name: "Jarka’s MacBook Air" is Jarkas-MacBook-Air.local.
            guard let (hostName, port) = await BonjourResolver.resolve(name: host.name, type: "_sftp-ssh._tcp.") else {
                Alerts.error(String(localized: "Could not connect to \(host.name)", comment: "%@ is a server name"),
                             detail: String(localized: "The computer did not answer on the network. It may be asleep or have left the network."))
                return nil
            }
            var c = URLComponents()
            c.scheme = "sftp"
            c.host = hostName
            if port != 22 { c.port = port }
            c.path = "/"
            guard let url = c.url else { return nil }
            return RemoteTarget(url)?.url(path: "/~")
        }
        // A Bonjour service URL: smb://Name._smb._tcp.local
        let service = proto == .webdav ? "_webdav._tcp" : "_\(proto.rawValue)._tcp"
        var c = URLComponents()
        c.scheme = proto.scheme
        c.host = "\(host.name).\(service).local"
        c.path = "/"
        guard let url = c.url else { return nil }
        switch await NetMount.mount(url, user: nil, password: nil, soft: proto == .smb, allowUI: true) {
        case .success(let mounted):
            VolumesStore.shared.refresh()
            return mounted
        case .failure(let message, _):
            Alerts.error(String(localized: "Could not connect to \(host.name)", comment: "%@ is a server name"), detail: message)
            return nil
        case .cancelled:
            return nil
        }
    }
}

/// Resolves a Bonjour service to the computer's host name and port (NetService is the API that
/// gives the host name; Network.framework only gives addresses).
@MainActor
final class BonjourResolver: NSObject, NetServiceDelegate {
    private var service: NetService?
    private var continuation: CheckedContinuation<(String, Int)?, Never>?
    private static var running: [BonjourResolver] = []

    static func resolve(name: String, type: String, timeout: TimeInterval = 5) async -> (String, Int)? {
        let resolver = BonjourResolver()
        running.append(resolver)
        defer { running.removeAll { $0 === resolver } }
        return await withCheckedContinuation { continuation in
            resolver.continuation = continuation
            let service = NetService(domain: "local.", type: type, name: name)
            resolver.service = service
            service.delegate = resolver
            service.resolve(withTimeout: timeout)
        }
    }

    private func finish(_ result: (String, Int)?) {
        continuation?.resume(returning: result)
        continuation = nil
        service?.stop()
    }

    nonisolated func netServiceDidResolveAddress(_ sender: NetService) {
        let host = sender.hostName.map { $0.hasSuffix(".") ? String($0.dropLast()) : $0 }
        let port = sender.port
        MainActor.assumeIsolated { finish(host.map { ($0, port) }) }
    }

    nonisolated func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        MainActor.assumeIsolated { finish(nil) }
    }
}
