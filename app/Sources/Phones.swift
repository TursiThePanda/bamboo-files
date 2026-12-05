import AppKit
import IOKit
import os

/// Android phones. Droidmount (github.com/TursiThePanda/droidmount) mounts a plugged-in phone
/// at /Volumes/<phone> through its simple-mtpfs file system on macFUSE (FSKit backend), so the
/// phone is an ordinary folder for Bamboo. A phone volume differs from a disk in a few ways
/// Bamboo has to respect:
/// - MTP keeps file contents only (the file system accepts permissions and extended attributes
///   and drops them), so copies to a phone send the data alone;
/// - the phone does not report changes, so a phone folder is checked every few seconds for
///   changes made through Bamboo or another app on this Mac;
/// - Eject unmounts directly, the way Droidmount's own Eject does: macOS's eject first asks the
///   volume for its path, and that request waits behind Finder's and Quick Look's for 10 to 17 s.
///
/// A phone volume is recognised by its file system ("macfuse") and by the simple-mtpfs process
/// that serves that mount point.
enum Phones {
    static let droidmountID = "io.github.tursithepanda.droidmount"
    static let droidmountPage = URL(string: "https://github.com/TursiThePanda/droidmount")!

    /// Where Droidmount's file system keeps a file it could not send to the phone.
    static let unsentFolder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Droidmount/unsent")

    /// Mount points of phone volumes, kept by VolumesStore. Read from the copy threads too.
    private static let mountPoints = OSAllocatedUnfairLock(initialState: Set<String>())

    static func setMountPoints(_ paths: Set<String>) {
        mountPoints.withLock { $0 = paths }
    }

    /// Whether `url` is on a phone.
    static func contains(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let path = url.standardizedFileURL.path
        return mountPoints.withLock { points in
            points.contains { path == $0 || path.hasPrefix($0 + "/") }
        }
    }

    /// The phone volumes among these mounted volumes.
    static func phoneVolumes(among urls: [URL], mounts: [String: MountTable.Entry]) -> Set<String> {
        // From the mount table: statfs on a hung mount would wait for it.
        let fuse = urls.map(\.path).filter { mounts[$0]?.type == "macfuse" }
        guard !fuse.isEmpty else { return [] }
        let served = simpleMTPFSMountPoints()
        return Set(fuse.filter { served.contains($0) })
    }

    static var unsentCount: Int {
        let items = (try? FileManager.default.contentsOfDirectory(atPath: unsentFolder.path)) ?? []
        return items.filter { !$0.hasPrefix(".") }.count
    }

    static var droidmountURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: droidmountID)
    }

    static var droidmountIsRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: droidmountID).isEmpty
    }

    // MARK: Eject

    @MainActor
    static func eject(_ url: URL) {
        let busy = FileQueue.shared.jobs.contains { job in
            switch job.state {
            case .waiting, .running, .paused: break
            default: return false
            }
            return contains(job.destination) || job.sources.contains { contains($0) }
        }
        if busy {
            Alerts.error(String(localized: "“\(url.lastPathComponent)” is in use", comment: "The placeholder is a phone's name."),
                         detail: String(localized: "Bamboo Files is still copying to or from the phone. Eject it when the copy has finished."))
            return
        }
        let path = url.path
        Task.detached {
            // The file system ends by itself once its volume is gone, and Droidmount does not
            // mount the phone again until it is plugged in again.
            guard unmount(path, MNT_FORCE) != 0 else { return }
            let err = errno
            guard isMounted(path) else { return }
            await MainActor.run {
                Alerts.error(String(localized: "Could not eject \(url.lastPathComponent)", comment: "The placeholder is a phone's name."),
                             NSError(domain: NSPOSIXErrorDomain, code: Int(err)))
            }
        }
    }

    /// From the kernel's mount table, so no request reaches the phone.
    private static func isMounted(_ path: String) -> Bool {
        var list: UnsafeMutablePointer<statfs>?
        let n = getmntinfo(&list, MNT_NOWAIT)
        guard n > 0, let list else { return false }
        return (0..<Int(n)).contains { cString(list[$0].f_mntonname) == path }
    }

    // MARK: Helpers

    private static func cString<T>(_ tuple: T) -> String {
        withUnsafeBytes(of: tuple) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    /// The mount points that running simple-mtpfs processes serve (the one argument of theirs
    /// that starts with /Volumes/).
    private static func simpleMTPFSMountPoints() -> Set<String> {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 32)
        let found = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var points: Set<String> = []
        for pid in pids.prefix(Int(max(0, found))) where pid > 0 {
            var name = [CChar](repeating: 0, count: 64)
            guard proc_name(pid, &name, UInt32(name.count)) > 0,
                  String(decoding: name.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self) == "simple-mtpfs" else { continue }
            for arg in arguments(of: pid) where arg.hasPrefix("/Volumes/") { points.insert(arg) }
        }
        return points
    }

    /// A process's arguments, from KERN_PROCARGS2: argc, the executable path, then argv.
    private static func arguments(of pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return [] }
        let argc = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        var i = MemoryLayout<Int32>.size
        while i < size && buffer[i] != 0 { i += 1 }     // executable path
        while i < size && buffer[i] == 0 { i += 1 }     // padding
        var args: [String] = []
        while args.count < argc && i < size {
            let start = i
            while i < size && buffer[i] != 0 { i += 1 }
            args.append(String(decoding: buffer[start..<i], as: UTF8.self))
            i += 1
        }
        return args
    }
}

/// Android phones plugged in over USB in File transfer mode, mounted or not. An unmounted one
/// shows in the sidebar so it is clear why it is missing: Droidmount is not installed or not
/// running, the phone is locked, or it was ejected.
///
/// Android announces File transfer as a USB interface whose name contains "MTP", whatever the
/// maker, so no list of vendors is needed.
@MainActor
final class PhoneDetector: ObservableObject {
    static let shared = PhoneDetector()

    /// The plugged-in phones in File transfer mode.
    @Published private(set) var phones: [PluggedPhone] = []
    /// Keys of the phones Bamboo Files has its own MTP session with (kept by MTPHousekeeping).
    @Published var sessions: Set<String> = []

    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []

    private init() {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(),
                           .defaultMode)
        let callback: IOServiceMatchingCallback = { _, iterator in
            while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
            MainActor.assumeIsolated { PhoneDetector.shared.rescanSoon() }
        }
        for type in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            if IOServiceAddMatchingNotification(port, type, IOServiceMatching("IOUSBHostInterface"),
                                                callback, nil, &iterator) == KERN_SUCCESS {
                // Draining the iterator arms the notification.
                while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
                iterators.append(iterator)
            }
        }
        rescan()
        MTPHousekeeping.start()
    }

    private var pending = false

    /// A phone brings several interfaces at once: look once they have all arrived.
    private func rescanSoon() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            MainActor.assumeIsolated {
                self?.pending = false
                self?.rescan()
            }
        }
    }

    private func rescan() {
        var found: [PluggedPhone] = []
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostInterface"),
                                           &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }
        while case let interface = IOIteratorNext(iterator), interface != 0 {
            defer { IOObjectRelease(interface) }
            guard let name = Self.string(interface, "kUSBString"), name.uppercased().contains("MTP") else { continue }
            var device: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(interface, kIOServicePlane, &device) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(device) }
            var product = String(localized: "Android phone", comment: "Name shown for a plugged-in phone that does not report its own name.")
            if let p = Self.string(device, "USB Product Name"), !p.isEmpty { product = p }
            // libusb on macOS numbers the bus from the top byte of the location ID and uses the
            // USB address as the device address; mtp-session opens the phone by those two.
            let location = Self.number(device, "locationID") ?? 0
            let address = Self.number(device, "USB Address") ?? 0
            let serial = (Self.string(device, "USB Serial Number") ?? "").lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
            let key = serial.isEmpty ? "usb" + String(location, radix: 16) : serial
            guard !found.contains(where: { $0.key == key }) else { continue }
            found.append(PluggedPhone(name: product, key: key, bus: location >> 24, address: address))
        }
        MTPPhones.set(found)
        if found != phones { phones = found }
    }

    private static func number(_ entry: io_registry_entry_t, _ key: String) -> Int? {
        (IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? NSNumber)?.intValue
    }

    private static func string(_ entry: io_registry_entry_t, _ key: String) -> String? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String
    }

    /// A phone that Droidmount or Bamboo Phones should mount but that has no volume yet:
    /// explains why, and offers to browse it in Bamboo Files meanwhile. Returns true when the
    /// user chose that.
    static func explain(_ phone: PluggedPhone) -> Bool {
        let alert = NSAlert()
        alert.messageText = String(localized: "\(phone.name) is not open as a disk yet", comment: "The placeholder is a phone's name, e.g. Pixel 9 Pro.")
        alert.informativeText = String(localized: """
            \(Phones.droidmountIsRunning ? "Droidmount" : "Bamboo Files") opens the phone as a disk \
            once it is unlocked. If you ejected it, unplug it and plug it in again. You can also \
            browse it here right away; Finder and other apps then do not see it, and the disk \
            cannot open while Bamboo Files uses the phone.
            """, comment: "The placeholder is the app that mounts phones: Droidmount or Bamboo Files.")
        alert.addButton(withTitle: String(localized: "Browse in Bamboo Files"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }
}
