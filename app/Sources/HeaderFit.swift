import CoreGraphics

/// What of the one-pane header fits beside the path. Plain arithmetic over the fixed widths of the
/// slots: measuring every variant (ViewThatFits) on each step of a window resize made it stutter.
struct HeaderFit: Equatable {
    /// How many of the buttons added in Settings are shown.
    var extras: Int
    /// +, View and Two Panes are in the ≡ menu.
    var isMenu: Bool
    var forward: Bool

    static let slot: CGFloat = 32
    /// The View button: the symbol of the view and an arrow.
    static let viewSlot: CGFloat = 46
    static let gap: CGFloat = 8
    /// The path keeps this much before +, View and Two Panes give way to ≡.
    static let minPath: CGFloat = 200
    /// And this much before a button added in Settings goes. It is in the menu bar.
    static let roomyPath: CGFloat = 320

    /// A capsule with its inset on both ends.
    private static func capsule(_ content: CGFloat) -> CGFloat { content + 8 }

    init(width: CGFloat, extras: Int) {
        let arrows = Self.capsule(2 * Self.slot + 2)
        // The leading margin and the gaps on both sides of the path.
        let around = Self.gap * 3 + arrows
        func path(_ shown: Int) -> CGFloat {
            width - around - Self.capsule(2 * Self.slot + Self.viewSlot + CGFloat(shown) * Self.slot)
        }
        self.extras = 0
        isMenu = false
        forward = true
        if width <= 0 { self.extras = extras; return }
        guard path(0) >= Self.minPath else {
            isMenu = true
            // In the narrowest window Forward goes too (Go > Forward, ⌘]), so the path can be read.
            forward = width - around - Self.capsule(Self.slot) >= Self.minPath - 20
            return
        }
        self.extras = stride(from: extras, to: 0, by: -1).first { path($0) >= Self.roomyPath } ?? 0
    }
}
