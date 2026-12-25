import AppKit
import Combine

/// Mounted volumes, split into local disks and network shares. Follows mounts and unmounts.
@MainActor
final class VolumesStore: ObservableObject {
    static let shared = VolumesStore()

    struct Volume: Identifiable, Hashable {
        let url: URL
        let name: String
        let isLocal: Bool
        let isEjectable: Bool
        let isInternal: Bool
        /// An Android phone mounted by Droidmount (see Phones).
        var isPhone = false
        /// For network volumes: the address they were mounted from (smb://host/share).
        let remoteURL: URL?
        var id: URL { url }

        /// The protocol a network volume was mounted with: from its address, else from its file
        /// system type. Worked out once per refresh, off the main thread.
        var protocolName: String?

        nonisolated static func protocolName(remoteURL: URL?, mount: MountTable.Entry?) -> String? {
            switch remoteURL?.scheme?.lowercased() {
            case "smb", "cifs": return "SMB"
            case "nfs": return "NFS"
            case "http", "https": return "WebDAV"
            case "afp": return "AFP"
            case "ftp": return "FTP"
            case "sftp", "ssh": return "SFTP"
            default: break
            }
            guard let mount else { return nil }
            switch mount.type {
            case "smbfs": return "SMB"
            case "nfs": return "NFS"
            case "webdav": return "WebDAV"
            case "afpfs": return "AFP"
            case "ftp": return "FTP"
            default:
                // sshfs on macFUSE shows "user@host:/path" as its source.
                if mount.from.contains("@") && mount.from.contains(":") { return "SFTP" }
                return mount.type.isEmpty ? nil : mount.type.uppercased()
            }
        }
    }

    @Published private(set) var local: [Volume] = []
    @Published private(set) var network: [Volume] = []

    private init() {
        refresh()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
                     NSWorkspace.didRenameVolumeNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { FileIcons.forgetReal(); LocalNames.shared.forget(); VolumesStore.shared.refresh(); TrashStore.shared.refresh() }
            }
        }
    }

    /// A scan is running; another was asked for meanwhile; who waits for the next result.
    private var scanning = false
    private var again = false
    private var waiting: [@MainActor () -> Void] = []

    /// Reads the mounted volumes off the main thread: a share whose server sleeps can block
    /// every call that touches it for a minute, and the window must not freeze meanwhile.
    /// `then` runs on the main thread once the lists are up to date.
    func refresh(then: (@MainActor () -> Void)? = nil) {
        if let then { waiting.append(then) }
        guard !scanning else { again = true; return }
        scanning = true
        Task.detached(priority: .userInitiated) {
            let (loc, net) = VolumesStore.scan()
            await MainActor.run { VolumesStore.shared.finish(loc, net) }
        }
    }

    private func finish(_ loc: [Volume], _ net: [Volume]) {
        local = loc
        network = net
        ServerStore.shared.volumesChanged(net)
        scanning = false
        if again {
            // Something changed while this scan ran: scan again and let the waiting wait for it.
            again = false
            refresh()
            return
        }
        let done = waiting
        waiting = []
        for call in done { call() }
    }

    private nonisolated static func scan() -> ([Volume], [Volume]) {
        let keys: [URLResourceKey] = [
            .volumeLocalizedNameKey, .volumeIsLocalKey, .volumeIsEjectableKey, .volumeIsRemovableKey,
            .volumeIsInternalKey, .volumeURLForRemountingKey, .volumeIsBrowsableKey,
        ]
        let urls = FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        var loc: [Volume] = [], net: [Volume] = []
        let mounts = MountTable.entries()
        let phones = Phones.phoneVolumes(among: urls, mounts: mounts)
        Phones.setMountPoints(phones)
        for url in urls {
            let v = try? url.resourceValues(forKeys: Set(keys))
            if v?.volumeIsBrowsable == false { continue }
            var volume = Volume(
                url: url,
                name: v?.volumeLocalizedName ?? url.lastPathComponent,
                isLocal: v?.volumeIsLocal ?? true,
                isEjectable: (v?.volumeIsEjectable ?? false) || (v?.volumeIsRemovable ?? false),
                isInternal: v?.volumeIsInternal ?? false,
                remoteURL: v?.volumeURLForRemounting)
            volume.isPhone = phones.contains(url.path)
            if !volume.isLocal {
                volume.protocolName = Volume.protocolName(remoteURL: volume.remoteURL, mount: mounts[url.path])
            }
            if volume.isLocal { loc.append(volume) } else { net.append(volume) }
        }
        return (loc, net)
    }

    func eject(_ url: URL) {
        if Phones.contains(url) { Phones.eject(url); return }
        // Ejected by hand in Bamboo is the same wish as Disconnect: it is not mounted again by itself (#73).
        ServerStore.shared.pause(mountedAt: url)
        Task.detached {
            do {
                try NSWorkspace.shared.unmountAndEjectDevice(at: url)
            } catch {
                await MainActor.run { Alerts.error(String(localized: "Could not eject \(url.lastPathComponent)", comment: "%@ is a disk name"), error) }
            }
        }
    }
}

/// The kernel's mount table. getmntinfo with MNT_NOWAIT answers from what the kernel already
/// knows, so unlike statfs or a file lookup it never waits for a server that does not answer.
enum MountTable {
    struct Entry: Sendable {
        let type: String
        /// What was mounted: //user@host/share, host:/path, a device.
        let from: String
    }

    /// Mount point path -> entry.
    static func entries() -> [String: Entry] {
        var list: UnsafeMutablePointer<statfs>?
        let n = getmntinfo(&list, MNT_NOWAIT)
        guard n > 0, let list else { return [:] }
        var result: [String: Entry] = [:]
        for i in 0..<Int(n) {
            result[string(list[i].f_mntonname)] = Entry(type: string(list[i].f_fstypename), from: string(list[i].f_mntfromname))
        }
        return result
    }

    static func isMountPoint(_ path: String) -> Bool { entries()[path] != nil }

    /// A path under /Volumes is usable when the volume it is on is mounted, and so is a path on a volume
    /// mounted anywhere else. Asked without touching the volume itself: one that sleeps or has stopped
    /// answering would hold the caller (#35, #101). Elsewhere the file system is the start-up disk and simply asked.
    static func isAvailable(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        let mounts = entries()
        if parts.count >= 2, parts[0] == "Volumes" { return mounts["/Volumes/" + parts[1]] != nil }
        if mounts.keys.contains(where: { $0 != "/" && (path == $0 || path.hasPrefix($0 + "/")) }) { return true }
        return FileManager.default.fileExists(atPath: path)
    }

    private static func string<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
