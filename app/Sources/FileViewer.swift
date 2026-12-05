import AppKit
import UniformTypeIdentifiers

/// Bamboo in place of Finder (David 2026-12-05), as far as macOS allows.
///
/// Two switches, both set and cleared together from Settings > General:
/// - NSFileViewer in the global defaults: the app NSWorkspace uses for "Show in Finder" /
///   "Reveal in Finder" in every other app. It reads it when that app starts, so apps already
///   running keep Finder until they are restarted.
/// - The default app for folders (public.folder): `open ~/Documents`, a folder opened from
///   another app, Open With.
/// The desktop, the Trash in the Dock and some system dialogs stay Finder's; macOS gives them to
/// no other app.
@MainActor
enum DefaultFileViewer {
    private static let key = "NSFileViewer" as CFString
    private static var bundleID: String { Bundle.main.bundleIdentifier ?? "cz.red-panda.bamboo" }
    private static let finder = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")

    static var isOn: Bool {
        let value = CFPreferencesCopyValue(key, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        return (value as? String) == bundleID
    }

    static func set(_ on: Bool, done: @escaping @MainActor (String?) -> Void) {
        CFPreferencesSetValue(key, on ? bundleID as CFString : nil,
                              kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        let app = on ? Bundle.main.bundleURL : finder
        NSWorkspace.shared.setDefaultApplication(at: app, toOpen: .folder) { error in
            let app = on ? "Finder" : "Bamboo Files"
            let message = error.map { String(localized: "Folders still open in \(app): \($0.localizedDescription)", comment: "First %@ is an app name (Finder or Bamboo Files), second the system's error message") }
            DispatchQueue.main.async { MainActor.assumeIsolated { done(message) } }
        }
    }
}

extension Notification.Name {
    /// A folder to open or files to reveal arrived from another app; a window should take it.
    static let externalOpen = Notification.Name("BambooExternalOpen")
}

/// Folders and reveals sent to Bamboo by other apps, waiting for a window to show them.
@MainActor
final class ExternalOpen {
    static let shared = ExternalOpen()

    enum Request {
        case folder(URL)
        /// Show these items selected in their folder.
        case reveal([URL])
    }

    private var pending: [Request] = []
    private var windowRequested = false
    /// Bamboo windows on screen; with none, a request opens one.
    var openWindows = 0

    func add(_ request: Request) {
        pending.append(request)
        NSApp.activate()
        NotificationCenter.default.post(name: .externalOpen, object: nil)
        // No window to take it (all closed): open one; it takes the request when it appears.
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                guard ExternalOpen.shared.openWindows == 0, !ExternalOpen.shared.pending.isEmpty,
                      !ExternalOpen.shared.windowRequested else { return }
                ExternalOpen.shared.windowRequested = true
                ExternalOpen.shared.openWindow()
            }
        }
    }

    /// Hands the waiting requests to the window that asks first.
    func take() -> [Request] {
        defer { pending = []; windowRequested = false }
        return pending
    }

    /// File > New Window, the same way the menu does it.
    private func openWindow() {
        // Found by its ⌘N item, not by the menu's title, which is translated.
        let isNewWindow: (NSMenuItem) -> Bool = { $0.keyEquivalent == "n" && $0.keyEquivalentModifierMask == [.command] }
        guard let file = NSApp.mainMenu?.items.compactMap(\.submenu).first(where: { $0.items.contains(where: isNewWindow) }),
              let index = file.items.firstIndex(where: isNewWindow)
        else { return }
        file.performActionForItem(at: index)
    }

    // MARK: Apple Events

    /// "Show in Finder" from other apps arrives as the Finder's reveal event (misc/mvis) once
    /// NSFileViewer names Bamboo. Registered before launch, so a reveal that starts Bamboo works too.
    func installHandlers() {
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleReveal(_:reply:)),
                                                     forEventClass: AEEventClass(kAEMiscStandards),
                                                     andEventID: AEEventID(kAEMakeObjectsVisible))
    }

    @objc private func handleReveal(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        let urls = Self.fileURLs(event.paramDescriptor(forKeyword: keyDirectObject))
        if !urls.isEmpty { add(.reveal(urls)) }
    }

    /// File URLs from a direct object that is one file or a list of them, in any of the forms
    /// apps send (alias, file URL, bookmark).
    private static func fileURLs(_ descriptor: NSAppleEventDescriptor?) -> [URL] {
        guard let descriptor else { return [] }
        if descriptor.numberOfItems > 0, descriptor.descriptorType == typeAEList {
            return (1...descriptor.numberOfItems).flatMap { fileURLs(descriptor.atIndex($0)) }
        }
        if let url = descriptor.coerce(toDescriptorType: typeFileURL)?.fileURLValue { return [url] }
        if let url = descriptor.fileURLValue { return [url] }
        return []
    }
}
