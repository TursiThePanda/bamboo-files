import AppKit
import os
import UniformTypeIdentifiers

// Android phones browsed by Bamboo itself over MTP, without macFUSE. A phone is one more
// server address, mtp://<phone key>/<storage>/<path>, served by the helper Contents/Helpers/
// mtp-session (one process per phone, see app/MTPHelper/mtp-session.c for the protocol).
//
// A disk always wins: when Droidmount or Bamboo Phones can mount the phone (macFUSE ready),
// Bamboo uses that volume and opens no session of its own. Only one program can hold a
// phone's MTP session, so Bamboo's session is closed as soon as a mounter is ready and no
// copy needs it, and when nothing uses it for a while. See DESIGN.md "Phones without macFUSE".

/// One plugged-in phone, as IOKit sees it.
struct PluggedPhone: Hashable, Sendable {
    /// Product name ("Pixel 9 Pro").
    let name: String
    /// The host part of the phone's addresses: its USB serial number, or its USB port.
    let key: String
    /// libusb's bus number and device address, which mtp-session opens.
    let bus: Int
    let address: Int

    var rootURL: URL { URL(string: "mtp://\(key)/")! }
}

/// The phones known to the helper side, kept current by PhoneDetector. Read from any thread.
enum MTPPhones {
    private static let phones = OSAllocatedUnfairLock(initialState: [String: PluggedPhone]())

    static func set(_ list: [PluggedPhone]) {
        phones.withLock { $0 = Dictionary(list.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a }) }
    }

    static func phone(_ key: String) -> PluggedPhone? { phones.withLock { $0[key] } }

    /// The phone's name for a mtp:// address, for tabs and the path bar.
    static func name(_ key: String) -> String {
        phone(key)?.name ?? String(localized: "Android phone", comment: "Name shown for a plugged-in phone that does not report its own name.")
    }
}

/// Bamboo's MTP sessions, one per phone.
final class MTPSessions: @unchecked Sendable {
    static let shared = MTPSessions()
    private let lock = NSLock()
    private var clients: [String: MTPClient] = [:]
    private var opening: [String: NSLock] = [:]

    func client(for url: URL) throws -> MTPClient {
        guard let target = RemoteTarget(url), target.scheme == "mtp" else {
            throw RemoteError.connection(String(localized: "Not a phone address"))
        }
        let key = target.host
        let gate = lock.withLock { () -> NSLock in
            if let g = opening[key] { return g }
            let g = NSLock()
            opening[key] = g
            return g
        }
        gate.lock()
        defer { gate.unlock() }
        if let c = lock.withLock({ clients[key] }), c.isAlive { return c }
        guard let phone = MTPPhones.phone(key) else {
            throw RemoteError.connection(String(localized: "The phone is not plugged in."))
        }
        let c = try MTPClient(phone: phone)
        lock.withLock { clients[key] = c }
        return c
    }

    /// The open session of a phone, or nil. Never opens one.
    func openClient(_ key: String) -> MTPClient? { lock.withLock { clients[key] }.flatMap { $0.isAlive ? $0 : nil } }

    /// Keys of the phones with an open session.
    var openKeys: [String] { lock.withLock { clients.filter { $0.value.isAlive }.map(\.key) } }

    func lastUse(_ key: String) -> Date? { lock.withLock { clients[key]?.lastUse } }

    /// Whether something the user asked for is running on the session (not a thumbnail).
    func isBusy(_ key: String) -> Bool { lock.withLock { clients[key]?.isBusy ?? false } }

    /// Ends the session, so another app (Droidmount, Bamboo Phones) can open the phone.
    func close(_ key: String) {
        let c = lock.withLock { clients.removeValue(forKey: key) }
        c?.close()
    }
}

extension MTPClient {
    static var helper: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/mtp-session") }

    convenience init(phone: PluggedPhone) throws {
        try self.init(key: phone.key, helper: Self.helper, arguments: ["--bus", String(phone.bus), "--address", String(phone.address)])
    }
}

/// Keeps Bamboo's MTP sessions out of the way of the disk mount, every few seconds:
/// - a phone that is unplugged takes its tabs home;
/// - a session ends when a mounter (Droidmount, Bamboo Phones) is ready and no copy needs it,
///   or when no tab shows the phone and nothing was asked of it for 30 s;
/// - a tab on a phone that now has a volume moves to the same folder on the volume.
@MainActor
enum MTPHousekeeping {
    private static var timer: Timer?
    static let idleClose: TimeInterval = 30
    /// Phones the user chose to browse in Bamboo although a mounter is ready: their session is
    /// not ended for the mounter's sake. Forgotten when the phone is unplugged.
    static var browsedByChoice: Set<String> = []

    static func start() {
        guard timer == nil else { return }
        MTPThumbs.clientFor = { MTPSessions.shared.openClient($0) }
        MTPThumbs.videoFrame = { reader, name in
            let hint = UTType(filenameExtension: (name as NSString).pathExtension)?.identifier ?? "public.mpeg-4"
            return DecoderClient.rangedPosterJPEG(size: reader.size, typeHint: hint, maxPixels: 512) { reader.read(offset: $0, length: $1) }
        }
        MTPThumbs.startUp()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            MainActor.assumeIsolated { tick() }
        }
    }

    /// Whether Droidmount or Bamboo Phones would mount a plugged-in phone.
    static var mounterReady: Bool {
        let service = PhoneService.shared
        return Phones.droidmountIsRunning || (service.isAvailable && service.enabled && service.isReady && service.agentIsRunning)
    }

    /// The phone row's eject: end the session and send the phone's tabs home.
    static func eject(_ key: String) {
        if busyKeys.contains(key) {
            let name = MTPPhones.name(key)
            Alerts.error(String(localized: "“\(name)” is in use", comment: "The placeholder is a phone's name."),
                         detail: String(localized: "Bamboo Files is still copying to or from the phone. Eject it when the copy has finished."))
            return
        }
        MTPSessions.shared.close(key)
        browsedByChoice.remove(key)
        for tab in WindowRestore.openWindows.flatMap({ $0.panes.flatMap(\.tabs) }) where tab.url.isMTP && tab.url.host == key {
            tab.go(to: FileManager.default.homeDirectoryForCurrentUser, recordHistory: false)
        }
        PhoneDetector.shared.sessions.remove(key)
    }

    /// The same folder on the phone's disk. Droidmount's file system shows the storages as top
    /// folders, except a phone with one storage, whose contents are the top level; whichever
    /// of the two exists is the one.
    private static func onVolume(_ path: String, _ volume: URL) -> URL {
        let parts = path.split(separator: "/").map(String.init)
        let withStorage = parts.reduce(volume) { $0.appendingPathComponent($1) }
        let withoutStorage = parts.dropFirst().reduce(volume) { $0.appendingPathComponent($1) }
        if FileManager.default.fileExists(atPath: withStorage.path) { return withStorage }
        if FileManager.default.fileExists(atPath: withoutStorage.path) { return withoutStorage }
        return volume
    }

    /// Phones a copy in the queue still needs.
    static var busyKeys: Set<String> {
        Set(FileQueue.shared.jobs.compactMap { job -> [String]? in
            switch job.state {
            case .waiting, .running, .paused: return ([job.destination] + job.sources).filter(\.isMTP).compactMap(\.host)
            default: return nil
            }
        }.flatMap { $0 })
    }

    /// Tells the thumbnail queue which phones a copy needs (their thumbnails wait).
    static func publishBusy() { MTPThumbs.setCopying(busyKeys) }

    static func tick() {
        let plugged = Set(PhoneDetector.shared.phones.map(\.key))
        browsedByChoice.formIntersection(plugged)
        let tabs = WindowRestore.openWindows.flatMap { $0.panes.flatMap(\.tabs) }
        let volumes = VolumesStore.shared.local.filter(\.isPhone)

        for tab in tabs where tab.url.isMTP {
            let key = tab.url.host ?? ""
            if !plugged.contains(key) {
                tab.go(to: FileManager.default.homeDirectoryForCurrentUser, recordHistory: false)
            } else if let volume = volumes.first(where: { $0.name == MTPPhones.name(key) }) {
                tab.go(to: onVolume(tab.url.path, volume.url), recordHistory: false)
            }
        }

        let busy = busyKeys
        MTPThumbs.setCopying(busy)
        let shown = Set(tabs.filter { $0.url.isMTP }.compactMap { $0.url.host })
        let sessions = MTPSessions.shared
        for key in sessions.openKeys where !busy.contains(key) {
            let idle = Date().timeIntervalSince(sessions.lastUse(key) ?? .distantPast) > idleClose
            let yield = mounterReady && !browsedByChoice.contains(key)
            // A request the user asked for (RemoteEdits, RemoteFiles, a listing) is not cut off
            // to make room for a mounter or because nothing was asked for 30 s: it is running.
            let working = sessions.isBusy(key)
            if MTPClient.closesSession(plugged: plugged.contains(key), busy: working, yield: yield,
                                       idle: idle, shown: shown.contains(key)) {
                sessions.close(key)
            }
        }
        let open = Set(sessions.openKeys)
        if PhoneDetector.shared.sessions != open { PhoneDetector.shared.sessions = open }
    }
}
