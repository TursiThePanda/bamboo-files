import AppKit
import SwiftUI

/// Full Disk Access. Without it macOS asks once for each protected place Bamboo Files opens:
/// Desktop, Documents, Downloads, iCloud Drive and other cloud drives, network and removable
/// volumes. The Trash stays closed altogether. With it, nothing is asked. Only the user can
/// turn it on, in System Settings > Privacy & Security > Full Disk Access.
///
/// The grant belongs to the app's signing identity. build.sh pins that identity to the bundle
/// identifier, so a grant survives updates.
@MainActor
enum FileAccess {
    /// There is no API for this (Apple DTS: "we've never provided ANY method for officially
    /// confirming an app has FDA"); the advice is to try data that only Full Disk Access opens.
    /// The privacy database used to be that data, but since macOS 27 it cannot be opened even
    /// with the grant, so these folders are tried too. Reading the folder's list (not just
    /// access(2), which knows nothing of these rules) is what tells.
    static var hasFullDiskAccess: Bool {
        let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        let protected = ["Safari", "Mail", "Messages", "Application Support/com.apple.TCC"]
        return protected.contains { name in
            let path = library.appendingPathComponent(name).path
            guard let dir = opendir(path) else { return false }
            closedir(dir)
            return true
        }
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }

    private static let offeredKey = "offeredFullDiskAccess"

    /// Once, at the first launch without Full Disk Access: explain it and offer the settings page.
    static func offerOnce() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: offeredKey), !hasFullDiskAccess else { return }
        defaults.set(true, forKey: offeredKey)
        let alert = NSAlert()
        alert.messageText = String(localized: "Let Bamboo Files open all your folders?")
        alert.informativeText = String(localized: """
            Without Full Disk Access, macOS asks for each protected place the first time Bamboo Files \
            opens it: Desktop, Documents, Downloads, cloud drives, network and external disks. The \
            Trash stays closed.

            To give access once for all of them, turn on Bamboo Files in System Settings > Privacy & \
            Security > Full Disk Access. You can do it later from Settings > General.
            """)
        alert.addButton(withTitle: String(localized: "Open System Settings"))
        alert.addButton(withTitle: String(localized: "Not Now"))
        if alert.runModal() == .alertFirstButtonReturn { openSettings() }
    }
}

/// Settings > General > Access to files.
struct FileAccessSettings: View {
    @State private var granted = FileAccess.hasFullDiskAccess

    var body: some View {
        Section("Access to files") {
            LabeledContent("Full Disk Access") {
                HStack(spacing: 8) {
                    Label(granted ? "On" : "Off", systemImage: granted ? "checkmark.circle.fill" : "exclamationmark.circle")
                        .foregroundStyle(granted ? .green : .orange)
                    Button(granted ? "Open Settings" : "Turn On…") { FileAccess.openSettings() }
                }
            }
            Text(granted
                 ? "Bamboo Files can open every folder and the Trash without macOS asking."
                 : "macOS asks once for Desktop, Documents, Downloads, cloud drives and each kind of disk, and keeps the Trash closed. Turn on Bamboo Files in Privacy & Security > Full Disk Access to stop the questions. macOS may ask you to reopen Bamboo Files.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .onAppear { granted = FileAccess.hasFullDiskAccess }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            granted = FileAccess.hasFullDiskAccess
        }
    }
}
