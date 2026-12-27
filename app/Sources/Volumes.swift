import AppKit
import Combine
import notify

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
        seenMounts = VolumesStore.shownMounts()
        refresh()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
                     NSWorkspace.didRenameVolumeNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    VolumesStore.shared.seenMounts = VolumesStore.shownMounts()
                    VolumesStore.shared.mountsChanged()
                }
            }
        }
        // NSWorkspace hears of mounts from a queue of CoreFoundation's that asks each disk about itself. A
        // share that does not answer holds that queue for as long as it stays silent, and then no mount and
        // no unmount is announced at all: the list of disks stood still until the minute timer of the saved
        // servers came round, and a tab stayed on a disk that was gone. The kernel's own notices
        // (kNotifyVFSMount, kNotifyVFSUnmount) ask no volume. They come for every mount on the Mac, also for
        // those nobody is shown, so one only makes the app look at the mount table a second later.
        // On the main queue: the block is checked for the main actor when it runs.
        let noticed: @Sendable (Int32) -> Void = { _ in MainActor.assumeIsolated { VolumesStore.shared.lookAtMountsSoon() } }
        for name in ["com.apple.system.kernel.mount", "com.apple.system.kernel.unmount"] {
            var token: Int32 = 0
            notify_register_dispatch(name, &token, DispatchQueue.main, noticed)
        }
    }

    /// The volumes that are shown, as the lists were last brought up to date for them: mount point and what
    /// is mounted there. From the mount table alone, which asks no volume.
    private var seenMounts: [String: String] = [:]
    private var looking = false

    private nonisolated static func shownMounts() -> [String: String] {
        Dictionary(MountTable.list().filter { $0.1.isBrowsable }.map { ($0.0, $0.1.from) }, uniquingKeysWith: { _, last in last })
    }

    /// A volume came, went or was renamed.
    private func mountsChanged() {
        FileIcons.forgetReal(); LocalNames.shared.forget(); refresh(); TrashStore.shared.refresh()
    }

    /// The kernel told of a mount or an unmount. NSWorkspace gets a second to tell of it itself, as it does
    /// unless its queue is held. After that the mount table is compared with what the lists were made for.
    private func lookAtMountsSoon() {
        guard !looking else { return }
        looking = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            MainActor.assumeIsolated { VolumesStore.shared.lookAtMounts() }
        }
    }

    private func lookAtMounts() {
        looking = false
        let now = VolumesStore.shownMounts()
        guard now != seenMounts else { return }
        let gone = seenMounts.filter { now[$0.key] != $0.value }.map(\.key)
        seenMounts = now
        mountsChanged()
        for path in gone {
            NotificationCenter.default.post(name: .volumeGone, object: URL(fileURLWithPath: path, isDirectory: true))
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
        // On a Dispatch thread: the scan waits, and a thread of the cooperative pool must not.
        Task {
            guard let (loc, net) = try? await offMainBlocking({ VolumesStore.scan() }) else { return }
            VolumesStore.shared.finish(loc, net)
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

    private nonisolated static let keys: [URLResourceKey] = [
        .volumeLocalizedNameKey, .volumeIsLocalKey, .volumeIsEjectableKey, .volumeIsRemovableKey,
        .volumeIsInternalKey, .volumeURLForRemountingKey, .volumeIsBrowsableKey,
    ]

    /// What the last scans found, by mount point: used for a volume that does not answer now.
    nonisolated(unsafe) private static var lastKnown: [String: Volume] = [:]
    private nonisolated static let knownLock = NSLock()

    /// The usual scan asks every volume, so one that has stopped answering held it for ever: the list of
    /// disks was never brought up to date again and nothing that waits for a scan went on (#101). It gets
    /// three seconds. After that, and for as long as it has not come back, the list is made from the mount
    /// table, which answers without asking any volume, and each volume is asked on its own.
    private nonisolated static func scan() -> ([Volume], [Volume]) {
        let found = Patience.ask("volumes", wait: 3) { () -> [Volume] in
            let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
            return urls.compactMap { read($0) }
        } ?? fromMountTable()
        knownLock.withLock { lastKnown = Dictionary(found.map { ($0.url.path, $0) }, uniquingKeysWith: { a, _ in a }) }
        let mounts = MountTable.entries()
        let phones = Phones.phoneVolumes(among: found.map(\.url), mounts: mounts)
        Phones.setMountPoints(phones)
        var loc: [Volume] = [], net: [Volume] = []
        for var volume in found {
            volume.isPhone = phones.contains(volume.url.path)
            if !volume.isLocal {
                volume.protocolName = Volume.protocolName(remoteURL: volume.remoteURL, mount: mounts[volume.url.path])
            }
            if volume.isLocal { loc.append(volume) } else { net.append(volume) }
        }
        return (loc, net)
    }

    /// What one volume says of itself; nil for one that is not shown.
    private nonisolated static func read(_ url: URL) -> Volume? {
        guard let v = try? url.resourceValues(forKeys: Set(keys)) else {
            // A volume that answers with an error (a share whose server is gone) says nothing of itself. It
            // used to be listed as a local disk without an address, so its saved server counted as not
            // connected. The mount table still knows what it is.
            let entry = MountTable.entries()[url.path]
            return Volume(url: url, name: url.lastPathComponent, isLocal: entry?.from.hasPrefix("/dev/") ?? true,
                          isEjectable: url.path != "/", isInternal: false, remoteURL: entry?.remoteURL)
        }
        if v.volumeIsBrowsable == false { return nil }
        return Volume(
            url: url,
            name: v.volumeLocalizedName ?? url.lastPathComponent,
            isLocal: v.volumeIsLocal ?? true,
            isEjectable: (v.volumeIsEjectable ?? false) || (v.volumeIsRemovable ?? false),
            isInternal: v.volumeIsInternal ?? false,
            remoteURL: v.volumeURLForRemounting)
    }

    /// The volumes when one of them does not answer: each is asked on its own and given a moment. One that
    /// stays silent is shown as it was last seen, or else by what the mount table says of it, so it stays in
    /// the list (it can be ejected) and its saved server still counts as connected.
    private nonisolated static func fromMountTable() -> [Volume] {
        let known = knownLock.withLock { lastKnown }
        return MountTable.list().compactMap { path, entry -> Volume? in
            guard entry.isBrowsable else { return nil }
            let url = URL(fileURLWithPath: path, isDirectory: true)
            if let answer = Patience.ask("volume " + path, wait: 1.5, { Answer(volume: read(url)) }) { return answer.volume }
            return known[path] ?? Volume(
                url: url, name: path == "/" ? "/" : url.lastPathComponent, isLocal: entry.from.hasPrefix("/dev/"),
                isEjectable: path != "/", isInternal: false, remoteURL: entry.remoteURL)
        }
    }
    private struct Answer: Sendable { let volume: Volume? }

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
        /// Not marked as one the Finder leaves out (MNT_DONTBROWSE).
        var isBrowsable = true

        /// The address a network volume was mounted from, as macOS gives it for a volume that answers
        /// (smb://user@host/share), worked out from the mount table alone. Nil when the table does not say.
        var remoteURL: URL? { NetProtocol.mountSource(type: type, from: from) }
    }

    /// Mount point path -> entry.
    static func entries() -> [String: Entry] {
        Dictionary(list(), uniquingKeysWith: { _, last in last })
    }

    /// The same in the table's order. getfsstat into a buffer of its own: getmntinfo keeps one buffer for
    /// the whole process, and this is asked from several threads.
    static func list() -> [(String, Entry)] {
        let n = Int(getfsstat(nil, 0, MNT_NOWAIT))
        guard n > 0 else { return [] }
        let room = n + 8   // a volume mounted between the two calls
        let table = UnsafeMutablePointer<statfs>.allocate(capacity: room)
        defer { table.deallocate() }
        let got = Int(getfsstat(table, Int32(room * MemoryLayout<statfs>.stride), MNT_NOWAIT))
        return (0..<max(0, min(got, room))).map { i in
            (string(table[i].f_mntonname), Entry(type: string(table[i].f_fstypename), from: string(table[i].f_mntfromname),
                                                 isBrowsable: table[i].f_flags & UInt32(MNT_DONTBROWSE) == 0))
        }
    }

    static func isMountPoint(_ path: String) -> Bool { entries()[path] != nil }

    /// The name of the disk that is mounted at this item, or somewhere inside it: deleting the item would
    /// delete everything on that disk (#105). Nil for an ordinary item. Asks only for the real path of the
    /// folder the item is in.
    static func disk(at url: URL) -> String? {
        let folder = url.deletingLastPathComponent().path
        let real = realpath(folder, nil).map { p in defer { free(p) }; return String(cString: p) } ?? folder
        let paths = Set([url.plainPath, (real as NSString).appendingPathComponent(url.lastPathComponent)])
        let found = entries().keys.first { mount in paths.contains { mount == $0 || mount.hasPrefix($0 + "/") } }
        return found.map { ($0 as NSString).lastPathComponent }
    }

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

/// A disk, a share or a phone among items to delete: never deleted with everything on it (#105).
struct MountedDisk: LocalizedError {
    let name: String
    var errorDescription: String? {
        String(localized: "The disk “\(name)” is connected there, and deleting would delete everything on it. Eject it first.", comment: "%@ is a disk name")
    }

    /// Before the Trash or a delete: says that the item is a disk and offers to eject it. True when there was
    /// one, and nothing else is to be done then. By the mount table alone, so a silent share does not hold it.
    @MainActor static func isAmong(_ urls: [URL]) -> Bool {
        // Both written the same way: "/private/tmp/x" is "/tmp/x" in one and not in the other.
        let mounts = Set(MountTable.entries().keys.map { URL(fileURLWithPath: $0, isDirectory: true).plainPath })
        let disks = urls.filter { $0.isFileURL && mounts.contains($0.plainPath) }
        guard let first = disks.first else { return false }
        let alert = NSAlert()
        alert.messageText = String(localized: "“\(first.lastPathComponent)” is a disk, not a folder", comment: "%@ is a disk name")
        alert.informativeText = String(localized: "Deleting it would delete everything on it. To disconnect it, eject it.")
        alert.addButton(withTitle: String(localized: "Eject"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return true }
        for disk in disks { VolumesStore.shared.eject(disk) }
        return true
    }
}
