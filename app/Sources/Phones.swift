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
    static func phoneVolumes(among urls: [URL]) -> Set<String> {
        let fuse = urls.map(\.path).filter { fileSystemType($0) == "macfuse" }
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

    private static func fileSystemType(_ path: String) -> String {
        var info = statfs()
        guard statfs(path, &info) == 0 else { return "" }
        return cString(info.f_fstypename)
    }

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
                  String(cString: name) == "simple-mtpfs" else { continue }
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

    /// Product names of the plugged-in phones ("Pixel 9 Pro").
    @Published private(set) var plugged: [String] = []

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
        var names: [String] = []
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostInterface"),
                                           &iterator) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iterator) }
        while case let interface = IOIteratorNext(iterator), interface != 0 {
            defer { IOObjectRelease(interface) }
            guard let name = Self.string(interface, "kUSBString"), name.uppercased().contains("MTP") else { continue }
            var device: io_registry_entry_t = 0
            var product = String(localized: "Android phone", comment: "Name shown for a plugged-in phone that does not report its own name.")
            if IORegistryEntryGetParentEntry(interface, kIOServicePlane, &device) == KERN_SUCCESS {
                if let p = Self.string(device, "USB Product Name"), !p.isEmpty { product = p }
                IOObjectRelease(device)
            }
            names.append(product)
        }
        if names != plugged {
            let newPhone = names.count > plugged.count
            plugged = names
            // A phone just plugged in: if Bamboo Files is to open it and macFUSE is missing,
            // explain once what is needed.
            if newPhone { PhoneService.shared.showSetup(automatic: true) }
        }
    }

    private static func string(_ entry: io_registry_entry_t, _ key: String) -> String? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String
    }

    /// Explains why a plugged-in phone is not mounted, with the way to fix it.
    static func explain(_ name: String) {
        let service = PhoneService.shared
        let alert = NSAlert()
        alert.messageText = String(localized: "\(name) is not open", comment: "The placeholder is a phone's name, e.g. Pixel 9 Pro.")
        if service.isAvailable && !Phones.droidmountIsRunning {
            if !service.enabled {
                alert.informativeText = String(localized: "Opening Android phones is turned off in Settings > General.")
                alert.addButton(withTitle: String(localized: "Turn On"))
                alert.addButton(withTitle: String(localized: "Cancel"))
                if alert.runModal() == .alertFirstButtonReturn { service.enabled = true }
                return
            }
            service.refresh()
            if service.fileSystemExtension != .ok {
                service.showSetup()
                return
            }
        }
        if Phones.droidmountIsRunning || service.agentIsRunning {
            alert.informativeText = String(localized: """
                Unlock the phone: Android shares its files only while it is unlocked. If you ejected \
                it, unplug it and plug it in again.
                """)
            alert.runModal()
        } else if let app = Phones.droidmountURL {
            alert.informativeText = String(localized: """
                Bamboo Files opens Android phones through Droidmount, which is installed but not \
                running. Start it, then unlock the phone.
                """)
            alert.addButton(withTitle: String(localized: "Open Droidmount"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
            }
        } else {
            alert.informativeText = String(localized: """
                Bamboo Files opens Android phones through Droidmount, a free app by the same author \
                that shows the phone as a disk. Install it, then unlock the phone.
                """)
            alert.addButton(withTitle: String(localized: "Get Droidmount"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(Phones.droidmountPage) }
        }
    }
}
