import AppKit
import UserNotifications

/// Bamboo Phones: the small background app inside Bamboo Files that opens Android phones.
///
/// It runs Droidmount's USB watcher (`android-automount`, shipped unchanged in
/// Bamboo Files.app/Contents/Helpers), which mounts a phone plugged in for File transfer at
/// /Volumes/<phone> with Droidmount's `simple-mtpfs`, and turns the watcher's event lines into
/// notifications. Bamboo Files starts it while it is open, or installs a LaunchAgent that starts it at login
/// when phones should open with Bamboo Files closed too.
///
/// It steps aside while Droidmount.app runs, so the two never fight over a phone, and waits
/// while macFUSE is not installed: without it nothing could be mounted, and every plugged-in
/// phone would end in a misleading "unlock the phone" notice.
@main
@MainActor
final class PhoneAgent: NSObject, NSApplicationDelegate {
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        let app = NSApplication.shared
        let delegate = PhoneAgent()
        app.delegate = delegate
        app.setActivationPolicy(.prohibited)
        app.run()
    }

    private nonisolated static let droidmountID = "io.github.tursithepanda.droidmount"
    private static let macFUSE = "/Library/Filesystems/macfuse.fs"

    /// Bamboo Files.app/Contents/Library/LoginItems/Bamboo Phones.app -> Bamboo Files.app/Contents/Helpers
    private let helpers = Bundle.main.bundleURL
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Helpers")

    private var watcher: Process?
    private var buffer = Data()
    private var quitting = false
    private var timer: Timer?
    private var termSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Bamboo Files opens this app, and launchd starts it too when the LaunchAgent is loaded:
        // the later of two copies leaves, so only one watcher ever runs.
        let me = NSRunningApplication.current
        let older = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .contains { other in
                guard other.processIdentifier != me.processIdentifier else { return false }
                let a = other.launchDate ?? .distantPast, b = me.launchDate ?? .distantFuture
                return a < b || (a == b && other.processIdentifier < me.processIdentifier)
            }
        if older {
            quitting = true
            NSApp.terminate(nil)
            return
        }
        // launchd and `kill` end it with SIGTERM, which skips applicationWillTerminate: catch it
        // so the watcher still unmounts the phone and does not outlive this app.
        signal(SIGTERM, SIG_IGN)
        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        term.setEventHandler { NSApp.terminate(nil) }
        term.resume()
        termSource = term
        // Permission to notify is asked before the first notification, not at launch: most
        // people have no phone plugged in when they first open Bamboo Files.
        UNUserNotificationCenter.current().delegate = self
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == Self.droidmountID else { return }
                MainActor.assumeIsolated { self?.update() }
            }
        }
        // macFUSE may be installed while this runs.
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        update()
    }

    func applicationWillTerminate(_ notification: Notification) {
        quitting = true
        stopWatcher(wait: true)
    }

    private var shouldWatch: Bool {
        !quitting
            && FileManager.default.fileExists(atPath: Self.macFUSE)
            && NSRunningApplication.runningApplications(withBundleIdentifier: Self.droidmountID).isEmpty
    }

    private func update() {
        if shouldWatch { startWatcher() } else { stopWatcher(wait: false) }
    }

    /// The watcher and the file system it starts load macFUSE's library from /usr/local/lib, a
    /// folder the user can write to. A file put there by other software would run inside a
    /// process of this app, with Bamboo's Full Disk Access, so the library must carry macFUSE's
    /// own signature. The same check guards fskit-probe in Bamboo Files (PhoneService).
    /// It runs before every start of the watcher, so a swap while the agent runs is caught at
    /// the next restart; a swap in the instant between check and start is not (DESIGN.md).
    private static let fuseLibraryPath = "/usr/local/lib/libfuse3.4.dylib"

    /// Without the library there is nothing to check (and nothing to load): that is the normal
    /// state of a Mac with macFUSE's file system but no libfuse, and the agent stays quiet.
    private static var fuseLibraryExists: Bool { FileManager.default.fileExists(atPath: fuseLibraryPath) }

    private static var fuseLibraryIsGenuine: Bool {
        let library = URL(fileURLWithPath: fuseLibraryPath).resolvingSymlinksInPath()
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let text = "anchor apple generic and certificate leaf[subject.OU] = \"3T5GSNBU6W\"" as CFString
        guard SecStaticCodeCreateWithPath(library as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(text, [], &requirement) == errSecSuccess else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), requirement) == errSecSuccess
    }

    private var refusedLibrary = false

    // MARK: The watcher

    private func startWatcher() {
        guard watcher == nil else { return }
        // No library: quiet, as before this check existed (the timer looks again).
        guard Self.fuseLibraryExists else { return }
        guard Self.fuseLibraryIsGenuine else {
            // Said once; the timer tries again every few seconds in case macFUSE is reinstalled.
            if !refusedLibrary {
                refusedLibrary = true
                NSLog("Bamboo Phones: /usr/local/lib/libfuse3.4.dylib exists but is not signed by macFUSE; the phone watcher is not started")
                notify(String(localized: "Phones are not available"),
                       String(localized: "The macFUSE library is not signed by macFUSE. Reinstall macFUSE from Bamboo Files."))
            }
            return
        }
        refusedLibrary = false
        let process = Process()
        process.executableURL = helpers.appendingPathComponent("android-automount")
        process.arguments = [helpers.appendingPathComponent("simple-mtpfs").path]
        // Tells the file system to leave notifications about unsent files to this app.
        var environment = ProcessInfo.processInfo.environment
        environment["DROIDMOUNT_APP"] = "1"
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Self.log()
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            // End of file: the watcher closed its output. Without this the handler keeps firing
            // with empty data and takes a whole CPU core.
            if data.isEmpty { handle.readabilityHandler = nil; return }
            guard let agent = self else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { agent.read(data) } }
        }
        process.terminationHandler = { [weak self] ended in
            guard let agent = self else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { agent.ended(ended) } }
        }
        do {
            try process.run()
            watcher = process
        } catch {
            NSLog("Bamboo Phones: cannot start the watcher: \(error)")
        }
    }

    /// SIGTERM makes the watcher unmount the phone before it ends.
    private func stopWatcher(wait: Bool) {
        guard let process = watcher else { return }
        watcher = nil
        process.terminationHandler = nil
        process.terminate()
        guard wait else { return }
        let deadline = Date().addingTimeInterval(10)
        while process.isRunning && Date() < deadline { usleep(100_000) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }

    private func ended(_ process: Process) {
        guard watcher === process else { return }
        watcher = nil
        // It crashed or was killed: start again after a moment, if it is still wanted.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            MainActor.assumeIsolated { self?.update() }
        }
    }

    private static func log() -> FileHandle {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Bamboo Phones.log")
        // Kept small: started over when it passes 1 MB. O_NOFOLLOW: never write through a link.
        if let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int, size > 1_048_576 {
            try? FileManager.default.removeItem(at: url)
        }
        let fd = open(url.path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW, 0o644)
        return fd >= 0 ? FileHandle(fileDescriptor: fd, closeOnDealloc: true) : .nullDevice
    }

    // MARK: Events

    private func read(_ data: Data) {
        guard !data.isEmpty else { return }
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...newline)
            event(line)
        }
    }

    /// One line from the watcher: "@verb rest", fields in rest separated by tabs.
    private func event(_ line: String) {
        guard line.hasPrefix("@") else { return }
        let parts = line.dropFirst().split(separator: " ", maxSplits: 1).map(String.init)
        let verb = parts.first ?? ""
        let rest = parts.count > 1 ? parts[1] : ""
        let name = rest.components(separatedBy: "\t").first ?? rest
        switch verb {
        case "giveup":
            notify(String(localized: "\(name) did not open", comment: "Notification title; the placeholder is a phone's name."),
                   String(localized: "Unlock the phone and choose File transfer in its USB notification, then plug it in again."))
        case "hint":
            let hint = rest.split(separator: " ", maxSplits: 1).map(String.init)
            // The phone's name when the watcher knows it.
            let phone = hint.count > 1 ? hint[1] : nil
            if hint.first == "filetransfer" {
                notify(phone.map { String(localized: "\($0) is charging only", comment: "Notification title; the placeholder is a phone's name.") }
                           ?? String(localized: "The phone is charging only"),
                       String(localized: "To open its files, choose File transfer in the phone's USB notification."))
            } else if hint.first == "unlock" {
                notify(phone.map { String(localized: "Unlock \($0)", comment: "Notification title; the placeholder is a phone's name.") }
                           ?? String(localized: "Unlock the phone"),
                       String(localized: "Android shares its files only while the phone is unlocked."))
            }
        case "unsent":
            notify(String(localized: "\(name) was not copied to the phone", comment: "Notification title; the placeholder is a file name."),
                   String(localized: "Nothing is lost: a copy is in Unsent Files. Click to open them in Bamboo Files."),
                   opens: Self.unsentFolder)
        default:
            break
        }
    }

    private static let unsentFolder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Droidmount/unsent")

    /// `opens`: a folder Bamboo Files shows when the notification is clicked.
    private func notify(_ title: String, _ body: String, opens folder: URL? = nil) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if let folder { content.userInfo = ["open": folder.path] }
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        Task {
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
            try? await center.add(request)
        }
    }
}

extension PhoneAgent: UNUserNotificationCenterDelegate {
    /// A click on a notification that names a folder opens it in Bamboo Files, the app this
    /// agent lives in (Contents/Library/LoginItems inside it).
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        if let path = response.notification.request.content.userInfo["open"] as? String {
            let bamboo = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
            NSWorkspace.shared.open([URL(fileURLWithPath: path)], withApplicationAt: bamboo,
                                    configuration: NSWorkspace.OpenConfiguration())
        }
        completionHandler()
    }
}
