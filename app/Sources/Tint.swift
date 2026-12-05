import AppKit
import Combine
import SwiftUI

/// Bamboo's highlight colour (selection, active tab, current folder, controls). By default the
/// colour macOS uses for folder icons (System Settings > Appearance > "Icon, widget, and folder
/// color"), so highlights match the folders; Settings can pick another one.
/// There is no public API for the folder colour; it is the global default AppleIconAppearanceTintColor.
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
        choice = Settings.shared.$appColor.dropFirst().receive(on: RunLoop.main).sink { _ in
            MainActor.assumeIsolated { IconTint.shared.refresh() }
        }
    }

    private var choice: AnyCancellable?

    /// The folder colour chosen in System Settings.
    static func folderColor() -> NSColor {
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
        return new
    }

    func refresh() {
        let picked = AppColor(rawValue: Settings.shared.appColor) ?? .folder
        if picked != .folder {
            let new = picked.color
            if new != color { color = new }
            return
        }
        let new = Self.folderColor()
        if new != color { color = new }
    }
}

extension Color {
    /// Bamboo's highlight colour: the same as the folder icons in macOS.
    @MainActor static var bambooTint: Color { Color(nsColor: IconTint.shared.color) }
}

/// The colours Settings offers for highlights.
enum AppColor: String, CaseIterable, Identifiable {
    case folder, accent, bamboo, blue, purple, pink, red, orange, yellow, green, graphite
    var id: String { rawValue }
    var title: String {
        switch self {
        case .folder: return String(localized: "Folder colour (System Settings)")
        case .accent: return String(localized: "Accent colour (System Settings)")
        case .bamboo: return String(localized: "Bamboo", comment: "Colour name: the green of the Bamboo Files icon.")
        case .blue: return String(localized: "Blue", comment: "Colour name")
        case .purple: return String(localized: "Purple", comment: "Colour name")
        case .pink: return String(localized: "Pink", comment: "Colour name")
        case .red: return String(localized: "Red", comment: "Colour name")
        case .orange: return String(localized: "Orange", comment: "Colour name")
        case .yellow: return String(localized: "Yellow", comment: "Colour name")
        case .green: return String(localized: "Green", comment: "Colour name")
        case .graphite: return String(localized: "Graphite", comment: "Colour name")
        }
    }
    @MainActor var color: NSColor {
        switch self {
        case .folder: return IconTint.folderColor()
        case .accent: return .controlAccentColor
        // The green of the Bamboo Files icon.
        case .bamboo: return NSColor(srgbRed: 0.36, green: 0.58, blue: 0.20, alpha: 1)
        case .blue: return .systemBlue
        case .purple: return .systemPurple
        case .pink: return .systemPink
        case .red: return .systemRed
        case .orange: return .systemOrange
        case .yellow: return .systemYellow
        case .green: return .systemGreen
        case .graphite: return .systemGray
        }
    }
}

/// A details-view row whose selection is drawn in Bamboo's colour instead of the system blue.
final class TintedRowView: NSTableRowView {
    /// The inset table style draws its alternating stripes this far in from the row's edges;
    /// the selection and the hover band keep to the same edges.
    static let inset: CGFloat = 10
    /// The corner radius of those stripes.
    static let radius: CGFloat = 7

    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        let tint = MainActor.assumeIsolated { IconTint.shared.color }
        // The same soft wash as the other highlights (current folder, hover): a full-strength
        // band looked louder than the rest of the window. Paler still when the list is not active.
        let color = tint.withAlphaComponent(isEmphasized ? 0.42 : 0.22)
        color.setFill()
        var rect = bounds.insetBy(dx: TintedRowView.inset, dy: 0)
        // Neighbouring selected rows join into one band, as with the system style: the rounded
        // corners on a joined side are pushed outside the row and clipped off.
        let radius = TintedRowView.radius
        if isPreviousRowSelected { rect.origin.y -= radius; rect.size.height += radius }
        if isNextRowSelected { rect.size.height += radius }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: bounds).setClip()
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    // Text stays in its normal colour on the soft band, like in the path bar.
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    // MARK: Hover

    /// The row under the pointer gets a faint band, like the sidebar rows, so it is clear which
    /// one a click would hit.
    private var hovering = false {
        didSet { if hovering != oldValue { needsDisplay = true } }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self, userInfo: nil))
        // After a scroll the pointer can be over a different row without entering it.
        if let window {
            hovering = bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
        }
    }

    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false }

    override func prepareForReuse() {
        super.prepareForReuse()
        hovering = false
    }

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        guard hovering, !isSelected else { return }
        NSColor.labelColor.withAlphaComponent(0.09).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: TintedRowView.inset, dy: 0), xRadius: TintedRowView.radius, yRadius: TintedRowView.radius).fill()
    }
}

