import AppKit
import ServiceManagement
import SwiftUI

/// Opening Android phones without Droidmount.app: Bamboo Files ships Droidmount's programs and
/// runs them through Bamboo Phones, a small background app inside it
/// (Contents/Library/LoginItems). They need macFUSE, which only the user can install; this file
/// holds the switches, the checks and the setup window that explains it.
@MainActor
final class PhoneService: ObservableObject {
    static let shared = PhoneService()

    static let agentID = "cz.red-panda.bamboo.phones"
    private static let macFUSEBundle = "/Library/Filesystems/macfuse.fs"
    private static let macFUSEApp = macFUSEBundle + "/Contents/Resources/macfuse.app"
    /// The installer is checked against this signature before it is opened.
    private static let macFUSESigner = "Developer ID Installer: Benjamin Fleischer (3T5GSNBU6W)"

    private let defaults = UserDefaults.standard

    /// Open Android phones (Settings > General > Android phones).
    @Published var enabled: Bool {
        didSet { defaults.set(enabled, forKey: "phonesEnabled"); apply() }
    }
    /// Also while Bamboo Files is closed: a LaunchAgent starts Bamboo Phones at login.
    @Published var inBackground: Bool {
        didSet { defaults.set(inBackground, forKey: "phonesInBackground"); apply() }
    }
    /// The user chose Not Now in the setup window: it does not open by itself again.
    @Published var setupDeclined: Bool {
        didSet { defaults.set(setupDeclined, forKey: "phoneSetupDeclined") }
    }

    enum Check: Equatable { case unknown, checking, ok, missing }
    @Published private(set) var macFUSE: Check = .unknown
    @Published private(set) var fileSystemExtension: Check = .unknown
    @Published private(set) var installStatus: String?

    var isReady: Bool { macFUSE == .ok && fileSystemExtension == .ok }

    private var helpers: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers") }
    private var agentURL: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Library/LoginItems/Bamboo Phones.app")
    }

    /// A build made without a Droidmount checkout has no phone programs.
    var isAvailable: Bool {
        FileManager.default.isExecutableFile(atPath: helpers.appendingPathComponent("android-automount").path)
    }

    private init() {
        defaults.register(defaults: ["phonesEnabled": true])
        enabled = defaults.bool(forKey: "phonesEnabled")
        inBackground = defaults.bool(forKey: "phonesInBackground")
        setupDeclined = defaults.bool(forKey: "phoneSetupDeclined")
    }

    // MARK: Bamboo Phones

    /// At launch and whenever a switch changes.
    ///
    /// With "Also when Bamboo Files is closed" on, a LaunchAgent in ~/Library/LaunchAgents starts
    /// Bamboo Phones at login. Not an SMAppService login item: launchd pins an ad-hoc signed login
    /// item to its code hash and refuses to start it after every update (exit 78, EX_CONFIG) until
    /// the Mac restarts. A plist the user's own app writes carries no such pin.
    func apply() {
        guard isAvailable else { return }
        // Builds before 0.2 registered a login item: it can only fail now, so remove it.
        let legacy = SMAppService.loginItem(identifier: Self.agentID)
        if legacy.status == .enabled || legacy.status == .requiresApproval { try? legacy.unregister() }

        if enabled && inBackground { installLaunchAgent() } else { removeLaunchAgent() }
        if enabled { openAgent() } else { stopAgent() }
    }

    private func openAgent() {
        guard enabled else { return }
        // An agent started before an update still runs the old program: start the new one.
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: Self.agentID).first {
            let built = (try? agentProgram.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            guard let launched = running.launchDate, let built, built > launched else { return }
            running.terminate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.openAgent() }
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: agentURL, configuration: configuration)
    }

    /// When Bamboo Files quits: phones stay open only if they should while it is closed.
    func appWillQuit() {
        if !(enabled && inBackground) { stopAgent() }
    }

    var agentIsRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: Self.agentID).isEmpty
    }

    private func stopAgent() {
        NSRunningApplication.runningApplications(withBundleIdentifier: Self.agentID).forEach { $0.terminate() }
    }

    // MARK: Starting at login

    private static let launchAgentLabel = "cz.red-panda.bamboo.phones.agent"
    private var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(Self.launchAgentLabel).plist")
    }
    private var agentProgram: URL { agentURL.appendingPathComponent("Contents/MacOS/Bamboo Phones") }

    /// The user turned Bamboo Phones off in System Settings > General > Login Items & Extensions.
    var backgroundNeedsApproval: Bool {
        guard enabled, inBackground, FileManager.default.fileExists(atPath: launchAgentURL.path) else { return false }
        return SMAppService.statusForLegacyPlist(at: launchAgentURL) == .requiresApproval
    }

    /// Writes the plist when it is missing or names another copy of the app (moved or renamed),
    /// and loads it, which also starts the agent (RunAtLoad).
    /// launchctl runs on its own serial queue: it usually answers at once, but the main thread
    /// must not wait for it when it does not. Serial, so a quick off-on keeps its order.
    private static let launchQueue = DispatchQueue(label: "cz.red-panda.bamboo.launchagent")

    private func installLaunchAgent() {
        let url = launchAgentURL, job = domain + "/" + Self.launchAgentLabel, gui = domain
        let label = Self.launchAgentLabel, program = agentProgram.path
        Self.launchQueue.async {
            let plist: [String: Any] = [
                "Label": label,
                "ProgramArguments": [program],
                "RunAtLoad": true,
                // Restart after a crash; not after a normal quit (switched off, or a second copy).
                "KeepAlive": ["SuccessfulExit": false],
                "LimitLoadToSessionType": "Aqua",
                "ProcessType": "Interactive",
            ]
            let wanted = plist as NSDictionary
            let current = NSDictionary(contentsOf: url)
            if current == nil || current != wanted {
                if current != nil { Self.launchctl(["bootout", job]) }
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                wanted.write(to: url, atomically: true)
            }
            if Self.launchctl(["print", job]) != 0 {
                // Loading starts it (RunAtLoad). If Bamboo already opened an agent, the new one quits.
                Self.launchctl(["bootstrap", gui, url.path])
            }
        }
    }

    private func removeLaunchAgent() {
        let url = launchAgentURL, job = domain + "/" + Self.launchAgentLabel
        Self.launchQueue.async {
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            Self.launchctl(["bootout", job])
            try? FileManager.default.removeItem(at: url)
        }
    }

    private var domain: String { "gui/\(getuid())" }

    @discardableResult
    private nonisolated static func launchctl(_ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return -1 }
        process.waitUntilExit()
        return process.terminationStatus
    }

    // MARK: Checks

    private var probing = false
    private var registeredModules = false

    func refresh() {
        macFUSE = FileManager.default.fileExists(atPath: Self.macFUSEBundle) ? .ok : .missing
        guard macFUSE == .ok else { fileSystemExtension = .unknown; return }
        guard fileSystemExtension != .ok, !probing else { return }
        if !registeredModules { registerModules() }
        probing = true
        if fileSystemExtension == .unknown { fileSystemExtension = .checking }
        let probe = helpers.appendingPathComponent("fskit-probe")
        Task.detached {
            let ok = Self.probe(probe)
            await MainActor.run {
                self.fileSystemExtension = ok ? .ok : .missing
                self.probing = false
            }
        }
    }

    /// macFUSE's two file system extensions appear in System Settings only after its own
    /// app has run once.
    private func registerModules() {
        registeredModules = true
        guard FileManager.default.fileExists(atPath: Self.macFUSEApp) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.hides = true
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: Self.macFUSEApp), configuration: configuration)
    }

    /// Mounts an empty test volume through macFUSE's FSKit backend. It appears only when the
    /// extension is allowed; nothing else reports that.
    nonisolated private static func probe(_ tool: URL) -> Bool {
        let mountPoint = "/Volumes/BambooProbe"
        let process = Process()
        process.executableURL = tool
        process.arguments = [mountPoint]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        var mounted = false
        for _ in 0..<32 {
            if isMountPoint(mountPoint) { mounted = true; break }
            if !process.isRunning { break }
            Thread.sleep(forTimeInterval: 0.25)
        }
        if mounted { unmount(mountPoint, MNT_FORCE) }
        if process.isRunning { process.terminate() }
        return mounted
    }

    nonisolated private static func isMountPoint(_ path: String) -> Bool {
        var list: UnsafeMutablePointer<statfs>?
        let n = getmntinfo(&list, MNT_NOWAIT)
        guard n > 0, let list else { return false }
        return (0..<Int(n)).contains { index in
            withUnsafeBytes(of: list[index].f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } == path
        }
    }

    func openExtensionSettings() {
        registerModules()
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Installing macFUSE

    /// Downloads the latest macFUSE from its releases on GitHub, checks that the installer is
    /// signed by its developer and notarized by Apple, and opens it in Installer. The user goes
    /// through the installer and types the password; Bamboo Files never installs anything itself.
    func installMacFUSE() {
        guard installStatus == nil else { return }
        installStatus = String(localized: "Looking for the latest macFUSE…")
        Task {
            do {
                let package = try await Self.downloadInstaller { status in
                    Task { @MainActor in self.installStatus = status }
                }
                installStatus = nil
                NSWorkspace.shared.open(package)
            } catch {
                installStatus = nil
                let alert = NSAlert()
                alert.messageText = String(localized: "macFUSE could not be downloaded")
                alert.informativeText = String(localized: "\(error.localizedDescription)\n\nYou can download it from its website instead.", comment: "The placeholder is the error that stopped the download.")
                alert.addButton(withTitle: String(localized: "Open macFUSE Website"))
                alert.addButton(withTitle: String(localized: "Cancel"))
                if alert.runModal() == .alertFirstButtonReturn, let url = URL(string: "https://macfuse.github.io/") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }

    private struct InstallError: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    nonisolated private static func downloadInstaller(_ status: @escaping @Sendable (String) -> Void) async throws -> URL {
        struct Release: Decodable {
            struct Asset: Decodable { let name: String; let browser_download_url: URL }
            let tag_name: String
            let assets: [Asset]
        }
        let api = URL(string: "https://api.github.com/repos/macfuse/macfuse/releases/latest")!
        let (json, _) = try await URLSession.shared.data(from: api)
        let release = try JSONDecoder().decode(Release.self, from: json)
        guard let asset = release.assets.first(where: { $0.name.hasSuffix(".dmg") && !$0.name.contains("debug") }) else {
            throw InstallError(String(localized: "The latest macFUSE release has no disk image."))
        }
        let version = release.tag_name.replacingOccurrences(of: "macfuse-", with: "macFUSE ")
        status(String(localized: "Downloading \(version)…", comment: "Progress line; the placeholder is a release name such as macFUSE 5.1.0."))
        let (downloaded, _) = try await URLSession.shared.download(from: asset.browser_download_url)
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("BambooMacFUSE-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        // On any failure nothing stays behind; on success only the checked .pkg, for Installer.
        var succeeded = false
        defer { if !succeeded { try? FileManager.default.removeItem(at: work) } }
        let dmg = work.appendingPathComponent(asset.name)
        try FileManager.default.moveItem(at: downloaded, to: dmg)
        // Runs after the detach below (defers run last first): the image is not needed then.
        defer { try? FileManager.default.removeItem(at: dmg) }

        status(String(localized: "Checking the installer’s signature…"))
        let mountPoint = work.appendingPathComponent("image")
        try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        guard run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-mountpoint", mountPoint.path, dmg.path]).status == 0 else {
            throw InstallError(String(localized: "The macFUSE disk image could not be opened."))
        }
        defer { _ = run("/usr/bin/hdiutil", ["detach", "-quiet", mountPoint.path]) }
        let inside = (try? FileManager.default.contentsOfDirectory(atPath: mountPoint.path)) ?? []
        guard let name = inside.first(where: { $0.hasSuffix(".pkg") }) else {
            throw InstallError(String(localized: "The macFUSE disk image holds no installer."))
        }
        let package = work.appendingPathComponent(name)
        try FileManager.default.copyItem(at: mountPoint.appendingPathComponent(name), to: package)
        let check = run("/usr/sbin/pkgutil", ["--check-signature", package.path])
        guard check.status == 0, check.output.contains(macFUSESigner),
              check.output.contains("Notarization: trusted by the Apple notary service") else {
            try? FileManager.default.removeItem(at: package)
            throw InstallError(String(localized: "The downloaded installer is not signed by the macFUSE developer, so it was not opened."))
        }
        succeeded = true
        return package
    }

    nonisolated private static func run(_ tool: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        guard (try? process.run()) != nil else { return (-1, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    // MARK: The setup window

    private var window: NSWindow?

    /// Opens the setup window. `automatic` is a phone being plugged in: then it opens only if
    /// something is missing, once per launch, and never after Not Now.
    private var shownAutomatically = false

    func showSetup(automatic: Bool = false) {
        guard isAvailable else { return }
        if automatic {
            guard enabled, !setupDeclined, !shownAutomatically, !Phones.droidmountIsRunning else { return }
            refresh()
            guard macFUSE != .ok else {
                // The extension check takes a moment: decide when it is done.
                Task {
                    for _ in 0..<40 where fileSystemExtension == .checking || fileSystemExtension == .unknown {
                        try? await Task.sleep(for: .milliseconds(250))
                    }
                    if fileSystemExtension == .missing { openSetupWindow(); shownAutomatically = true }
                }
                return
            }
            shownAutomatically = true
        }
        openSetupWindow()
    }

    private func openSetupWindow() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 560),
                             styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.title = String(localized: "Android Phones")
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: PhoneSetupView { [weak self] in self?.window?.close() })
            w.center()
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}

/// Explains why macFUSE is needed and walks through the two steps only the user can do.
struct PhoneSetupView: View {
    @ObservedObject private var service = PhoneService.shared
    let close: () -> Void
    private let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "smartphone").font(.system(size: 34)).foregroundStyle(.tint)
                Text("Open Android phones in Bamboo Files").font(.title2.bold())
            }
            Text("A Mac cannot open an Android phone’s files by itself. Android shares them over MTP, which macOS does not understand. Bamboo Files includes Droidmount, which turns the phone into a disk, so you browse and copy its files like on a USB stick.")
            Text("For that, macOS needs **macFUSE**, a free and widely used add-on that lets apps show other kinds of disks. Many apps use it for cloud and network drives. Its developer signs it and Apple checks it before it can be installed. Bamboo Files uses it through FSKit, Apple’s own interface for such add-ons, so no kernel extension and no change to your Mac’s security settings is needed.")
            Text("Installing it asks for your password once, as every installer does. It can be removed at any time with its own uninstaller. Without it, Bamboo Files works as before, just without phones.")
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 12) {
                step(1, "Install macFUSE", done: service.macFUSE == .ok) {
                    if let status = service.installStatus {
                        HStack(spacing: 6) { ProgressView().controlSize(.small); Text(status).font(.callout) }
                    } else {
                        Button("Install macFUSE…") { service.installMacFUSE() }
                    }
                }
                step(2, "Allow its file system extension", done: service.fileSystemExtension == .ok) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("In System Settings, switch the list to By Category, click ⓘ beside File System Extensions and turn on macFUSE and macFUSE (local).")
                            .font(.callout).foregroundStyle(.secondary)
                        Button("Open System Settings") { service.openExtensionSettings() }
                            .disabled(service.macFUSE != .ok)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))

            if service.isReady {
                Label("Ready. Plug in the phone, unlock it and choose File transfer in its USB notification.",
                      systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
            Spacer(minLength: 0)
            HStack {
                if !service.isReady {
                    Button("Not Now") {
                        service.setupDeclined = true
                        close()
                    }
                    .help("Bamboo Files will not ask again. Settings > General > Android phones has Set Up… whenever you want it.")
                }
                Spacer()
                Button(service.isReady ? "Done" : "Close") { close() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { service.refresh() }
        .onReceive(timer) { _ in service.refresh() }
    }

    @ViewBuilder
    private func step(_ number: Int, _ title: LocalizedStringKey, done: Bool, @ViewBuilder action: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: done ? "checkmark.circle.fill" : "\(number).circle")
                .foregroundStyle(done ? .green : .secondary)
                .font(.title3)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                if !done { action() }
            }
        }
    }
}

/// Settings > General > Android phones.
struct PhoneSettings: View {
    @ObservedObject private var service = PhoneService.shared

    var body: some View {
        if service.isAvailable {
            Section("Android phones") {
                Toggle("Open Android phones plugged in over USB", isOn: $service.enabled)
                Toggle("Also when Bamboo Files is closed", isOn: $service.inBackground)
                    .disabled(!service.enabled)
                LabeledContent("macFUSE") {
                    HStack(spacing: 8) {
                        Text(statusText).foregroundStyle(service.isReady ? .green : .orange)
                        Button("Set Up…") { service.showSetup() }
                    }
                }
                Text(footnote).font(.callout).foregroundStyle(.secondary)
            }
            .onAppear { service.refresh() }
        }
    }

    private var statusText: String {
        switch (service.macFUSE, service.fileSystemExtension) {
        case (.missing, _): return String(localized: "Not installed", comment: "macFUSE status in Settings.")
        case (.ok, .ok): return String(localized: "Ready", comment: "macFUSE status in Settings.")
        case (.ok, .missing): return String(localized: "Extension not allowed", comment: "macFUSE status in Settings.")
        default: return String(localized: "Checking…", comment: "macFUSE status in Settings.")
        }
    }

    private var footnote: String {
        if service.backgroundNeedsApproval {
            return String(localized: "macOS needs your approval for Bamboo Phones to run in the background: System Settings > General > Login Items & Extensions.")
        }
        if Phones.droidmountIsRunning {
            return String(localized: "Droidmount is running, so it opens the phones and Bamboo Files shows them.")
        }
        return String(localized: "A phone opens as a disk under This Mac. Copies to it carry the file contents only. With the second switch, phones open even while Bamboo Files is closed, through a small background item called Bamboo Phones.")
    }
}
