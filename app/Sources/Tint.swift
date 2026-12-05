import AppKit
import Combine
import SwiftUI

/// The colour macOS uses for folder icons (System Settings > Appearance > "Icon, widget, and
/// folder color"). Bamboo takes it for its own highlights so they match the folders.
/// There is no public API for it; the setting is the global default AppleIconAppearanceTintColor.
@MainActor
final class IconTint: ObservableObject {
    static let shared = IconTint()
    @Published private(set) var color: NSColor = .controlAccentColor

    private init() {
        refresh()
        // The setting can change while Bamboo runs; re-read it when the app comes back to front
        // and when macOS announces an appearance change.
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                               object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { IconTint.shared.refresh() }
        }
        for name in ["AppleColorPreferencesChangedNotification", "AppleInterfaceThemeChangedNotification"] {
            DistributedNotificationCenter.default().addObserver(forName: .init(name), object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { IconTint.shared.refresh() }
            }
        }
    }

    func refresh() {
        let name = UserDefaults.standard.string(forKey: "AppleIconAppearanceTintColor") ?? ""
        let new: NSColor
        switch name.lowercased() {
        case "blue": new = .systemBlue
        case "purple": new = .systemPurple
        case "pink": new = .systemPink
        case "red": new = .systemRed
        case "orange": new = .systemOrange
        case "yellow": new = .systemYellow
        case "green": new = .systemGreen
        case "graphite", "gray", "grey": new = .systemGray
        default: new = .controlAccentColor
        }
        if new != color { color = new }
    }
}

extension Color {
    /// Bamboo's highlight colour: the same as the folder icons in macOS.
    @MainActor static var bambooTint: Color { Color(nsColor: IconTint.shared.color) }
}
