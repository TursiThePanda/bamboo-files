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
    /// macOS's folder colour, which folder icons are recoloured from (FolderIcon).
    @Published private(set) var folderColor: NSColor = IconTint.folderColor()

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
        let folder = Self.folderColor()
        if folder != folderColor { folderColor = folder }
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
    /// A symbol on a surface filled with it: white, but black on yellow, where white cannot be seen.
    @MainActor static var onBambooTint: Color {
        guard let c = IconTint.shared.color.usingColorSpace(.sRGB) else { return .white }
        return 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent > 0.72 ? .black : .white
    }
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


// MARK: One colour everywhere

extension View {
    /// Bamboo's highlight colour for every control in the view, followed as it changes. Each
    /// window's root view gets it; windows do not inherit it from one another.
    func bambooTinted() -> some View { modifier(BambooTinted()) }
}

private struct BambooTinted: ViewModifier {
    @ObservedObject private var tint = IconTint.shared
    func body(content: Content) -> some View { content.tint(Color(nsColor: tint.color)) }
}

/// Folder icons in Bamboo's highlight colour. macOS draws them in the folder colour of System
/// Settings; when Settings in Bamboo picks another colour, the icons are recoloured to match:
/// the tinted pixels take the new hue, their saturation and brightness scaled by how the two
/// colours differ, so the shading and the engraved glyphs stay. Grey to colour and colour to
/// grey (Graphite) are handled too.
@MainActor
enum FolderIcon {
    /// The icon to show for a folder: the same image when no recolouring is needed.
    static func themed(_ icon: NSImage) -> NSImage {
        guard let shift = currentShift() else { return icon }
        return NSImage(size: icon.size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current else { return false }
            let scale = context.cgContext.userSpaceToDeviceSpaceTransform.a
            var proposed = rect
            guard let source = icon.cgImage(forProposedRect: &proposed, context: context,
                                            hints: [.ctm: AffineTransform(scale: max(scale, 1))]),
                  let recoloured = recolour(source, shift) else {
                icon.draw(in: rect)
                return true
            }
            context.cgContext.draw(recoloured, in: rect)
            return true
        }
    }

    /// The icon of a folder at `url`, themed; other items (apps, packages, files) unchanged.
    static func icon(forFile path: String, isFolder: Bool) -> NSImage {
        let icon = NSWorkspace.shared.icon(forFile: path)
        return isFolder ? themed(icon) : icon
    }

    struct Shift: Equatable {
        var hue: CGFloat
        var saturation: CGFloat   // target saturation
        var saturationScale: CGFloat
        var brightnessScale: CGFloat
        var fromGrey: Bool
        var toGrey: Bool
    }

    private static func hsb(_ color: NSColor) -> (CGFloat, CGFloat, CGFloat) {
        let c = color.usingColorSpace(.sRGB) ?? color
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return (h, s, b)
    }

    /// Nil when the folders already have Bamboo's colour.
    static func currentShift() -> Shift? {
        let picked = AppColor(rawValue: Settings.shared.appColor) ?? .folder
        guard picked != .folder else { return nil }
        let (sh, ss, sb) = hsb(IconTint.folderColor())
        let (th, ts, tb) = hsb(IconTint.shared.color)
        let fromGrey = ss < 0.15, toGrey = ts < 0.15
        if fromGrey && toGrey { return nil }
        if !fromGrey && !toGrey && abs(sh - th) < 0.02 && abs(ss - ts) < 0.05 && abs(sb - tb) < 0.05 { return nil }
        return Shift(hue: th, saturation: ts,
                     saturationScale: fromGrey ? 1 : ts / max(ss, 0.01),
                     brightnessScale: tb / max(sb, 0.01),
                     fromGrey: fromGrey, toGrey: toGrey)
    }

    private static func recolour(_ image: CGImage, _ shift: Shift) -> CGImage? {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
        for i in stride(from: 0, to: w * h * 4, by: 4) {
            let a = CGFloat(px[i + 3]) / 255
            guard a > 0 else { continue }
            var r = CGFloat(px[i]) / 255 / a, g = CGFloat(px[i + 1]) / 255 / a, b = CGFloat(px[i + 2]) / 255 / a
            let maxC = max(r, g, b), minC = min(r, g, b)
            let v = maxC, s = maxC > 0 ? (maxC - minC) / maxC : 0
            let newS: CGFloat, newV: CGFloat
            if shift.toGrey {
                // Graphite keeps the grey's own faint cool cast, never more.
                newS = min(s, shift.saturation)
                newV = v
            } else if shift.fromGrey {
                // A grey folder has no tinted pixels to find: colour all of it by its lightness.
                newS = shift.saturation * 0.85 * (1 - s) + s
                newV = min(1, v * (0.75 + 0.25 * shift.brightnessScale))
            } else {
                // Only the tinted pixels; white paper, shadows and grey parts keep their colour.
                guard s > 0.12 else { continue }
                newS = min(1, s * shift.saturationScale)
                newV = min(1, v * shift.brightnessScale)
            }
            (r, g, b) = rgb(shift.hue, newS, newV)
            px[i] = UInt8(max(0, min(255, (r * a * 255).rounded())))
            px[i + 1] = UInt8(max(0, min(255, (g * a * 255).rounded())))
            px[i + 2] = UInt8(max(0, min(255, (b * a * 255).rounded())))
        }
        return ctx.makeImage()
    }

    private static func rgb(_ h: CGFloat, _ s: CGFloat, _ v: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
        let i = Int(h * 6) % 6, f = h * 6 - floor(h * 6)
        let p = v * (1 - s), q = v * (1 - f * s), t = v * (1 - (1 - f) * s)
        switch i {
        case 0: return (v, t, p)
        case 1: return (q, v, p)
        case 2: return (p, v, t)
        case 3: return (p, q, v)
        case 4: return (t, p, v)
        default: return (v, p, q)
        }
    }
}
