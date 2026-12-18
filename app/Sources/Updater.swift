import AppKit
import Sparkle
import SwiftUI

/// Automatic updates with Sparkle, set up the way Droidmount does it.
///
/// The feed (SUFeedURL in Info.plist) is the appcast.xml attached to the latest release on
/// GitHub. Every update must carry an EdDSA signature that matches SUPublicEDKey, so a download
/// that was changed on the way, or on the server, is refused. Bamboo checks once a day unless
/// that is switched off in Settings > General.
@MainActor
final class Updater: NSObject, ObservableObject {
    static let shared = Updater()

    private var controller: SPUStandardUpdaterController!
    private var observations: [NSKeyValueObservation] = []
    @Published private(set) var canCheck = false
    @Published private(set) var lastCheck: Date?

    private var updater: SPUUpdater { controller.updater }

    /// False in a build without a signing key or feed (made by hand without
    /// app/sparkle-public-key.txt): such a build would only show Sparkle's error.
    let isConfigured: Bool = {
        let info = Bundle.main.infoDictionary ?? [:]
        let key = info["SUPublicEDKey"] as? String ?? ""
        let feed = info["SUFeedURL"] as? String ?? ""
        return !AppIdentity.isDevelopment && !key.isEmpty && !key.hasPrefix("@")
            && (feed.hasPrefix("https://") || feed.hasPrefix("http://127.0.0.1"))
    }()

    private override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: isConfigured, updaterDelegate: nil,
                                                  userDriverDelegate: nil)
        observations = [
            updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.canCheck = self.updater.canCheckForUpdates
                }
            },
            updater.observe(\.lastUpdateCheckDate, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.lastCheck = self.updater.lastUpdateCheckDate
                }
            },
        ]
    }

    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }

    var checksAutomatically: Bool {
        get { updater.automaticallyChecksForUpdates }
        set { objectWillChange.send(); updater.automaticallyChecksForUpdates = newValue }
    }

    var installsAutomatically: Bool {
        get { updater.automaticallyDownloadsUpdates }
        set { objectWillChange.send(); updater.automaticallyDownloadsUpdates = newValue }
    }

    var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        return "\(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?"))"
    }
}

/// Bamboo Files > Check for Updates…, under About as in other Mac apps.
struct UpdateCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .appInfo) { CheckForUpdatesButton() }
    }
}

private struct CheckForUpdatesButton: View {
    @ObservedObject private var updater = Updater.shared

    var body: some View {
        Button("Check for Updates…") { updater.checkForUpdates() }
            .disabled(!updater.canCheck || !updater.isConfigured)
    }
}
