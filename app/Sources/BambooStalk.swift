import SwiftUI

/// How the path is drawn (Settings > View; David, 2026-12-28).
enum PathLook: String, CaseIterable, Identifiable {
    case arrows, bamboo, lines
    var id: String { rawValue }

    var title: String {
        switch self {
        case .bamboo: return String(localized: "Bamboo stalk", comment: "Look of the path in the header: a stalk of bamboo")
        case .arrows: return String(localized: "Arrows", comment: "Look of the path in the header: a row of arrows")
        case .lines: return String(localized: "Dividing lines", comment: "Look of the path in the header: plain names with short vertical lines between them")
        }
    }
    /// The names of the folders before the current one: darker on the tint of the stalk, where the usual
    /// grey is hard to read.
    var nameColor: Color { self == .bamboo ? Color.primary.opacity(0.78) : .secondary }
    /// Between two pieces. Arrows overlap by the tip, which leaves 2 pt between them.
    var spacing: CGFloat {
        switch self {
        case .bamboo: return StalkSegment.gap
        case .arrows: return 2 - ArrowSegment.tip
        case .lines: return DividedPiece.line
        }
    }
    /// Space before and after the text of a piece.
    func lead(first: Bool) -> CGFloat { first ? 14 : self == .arrows ? ArrowSegment.tip + 7 : 11 }
    var trail: CGFloat { self == .arrows ? ArrowSegment.tip + 6 : 11 }
    /// Where a piece takes the mouse.
    func hitShape(first: Bool) -> AnyShape {
        self == .arrows ? AnyShape(ArrowSegment(notched: !first)) : AnyShape(Rectangle())
    }
}

/// The drawing behind one piece of the path, in the look chosen in Settings.
struct PathPiece: View {
    let look: PathLook
    var isFirst = false
    var isCurrent = false
    var hover = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        switch look {
        case .bamboo: StalkPiece(isFirst: isFirst, isCurrent: isCurrent, hover: hover)
        case .arrows:
            ArrowSegment(notched: !isFirst)
                .fill(isCurrent ? Color.bambooTint.opacity(hover ? 0.36 : 0.28) : ArrowSegment.pieceFill(scheme, hover: hover))
                .overlay {
                    // The gap to the next folder, in the highlight colour (David, 2026-12-28).
                    if !isCurrent {
                        ArrowJoint().stroke(Color.bambooTint.opacity(0.9), style: StrokeStyle(lineWidth: 1.5, lineJoin: .miter))
                            .offset(x: 1)
                    }
                }
        case .lines: DividedPiece(isLast: isCurrent, hover: hover)
        }
    }
}

/// The path as a stalk of bamboo (David, 2026-12-28): every folder is one piece of the stalk, and the
/// pieces meet in a joint, where the stalk is a little thicker and has a thin ring. Kept quiet: only the
/// current folder is clearly tinted.
struct StalkSegment: Shape {
    /// Between two pieces; the ring of the joint fills it.
    static let gap: CGFloat = 1.5
    /// How much thinner the stalk is between the joints, above and below.
    static let waist: CGFloat = 2

    /// The first piece has a round end instead of a joint on its left.
    var isFirst = false

    func path(in rect: CGRect) -> Path {
        let top = rect.minY + Self.waist, bottom = rect.maxY - Self.waist
        // Where the thickening towards a joint begins, and how steeply it ends.
        let flare: CGFloat = 9, bend: CGFloat = 2
        var p = Path()
        if isFirst {
            let r = min((bottom - top) / 2, rect.width / 2)
            let left = rect.minX + Self.waist
            p.move(to: CGPoint(x: left + r, y: bottom))
            p.addArc(center: CGPoint(x: left + r, y: rect.midY), radius: r, startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
        } else {
            p.move(to: CGPoint(x: rect.minX + flare, y: bottom))
            p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY), control: CGPoint(x: rect.minX + bend, y: bottom))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
            p.addQuadCurve(to: CGPoint(x: rect.minX + flare, y: top), control: CGPoint(x: rect.minX + bend, y: top))
        }
        p.addLine(to: CGPoint(x: rect.maxX - flare, y: top))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.maxX - bend, y: top))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - flare, y: bottom), control: CGPoint(x: rect.maxX - bend, y: bottom))
        p.closeSubpath()
        return p
    }
}

/// The drawing behind one piece of the path, with the ring of the joint at its end.
struct StalkPiece: View {
    var isFirst = false
    var isCurrent = false
    var hover = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        StalkSegment(isFirst: isFirst)
            .fill(Color.bambooTint.opacity(tint))
            .overlay(alignment: .trailing) {
                Capsule()
                    .fill(Color.bambooTint.opacity(contrast == .increased ? 1 : 0.95))
                    .frame(width: StalkSegment.gap)
                    .offset(x: StalkSegment.gap)
            }
    }

    private var tint: Double {
        if isCurrent { return hover ? 0.68 : 0.6 }
        // Light glass takes more colour before it shows.
        return scheme == .dark ? (hover ? 0.34 : 0.22) : (hover ? 0.42 : 0.3)
    }
}

/// Plain names with a short vertical line between two folders, clear of the edges of the bar. No tint:
/// the current folder is the bold one.
struct DividedPiece: View {
    nonisolated static let line: CGFloat = 1
    static let height: CGFloat = 14

    var isLast = false
    var hover = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        RoundedRectangle(cornerRadius: 7)
            .fill(Color.primary.opacity(hover ? 0.1 : 0))
            .padding(.horizontal, 3).padding(.vertical, 4)
            .overlay(alignment: .trailing) {
                if !isLast {
                    Rectangle().fill(Color.primary.opacity(contrast == .increased ? 0.8 : 0.3))
                        .frame(width: Self.line, height: Self.height)
                        .offset(x: Self.line)
                }
            }
    }
}

/// Two small leaves at the end of the stalk, where there is room for them.
struct StalkLeaves: View {
    static let width: CGFloat = 24

    var body: some View {
        ZStack {
            Leaf(from: CGPoint(x: 0.04, y: 0.49), to: CGPoint(x: 0.96, y: 0.2)).fill(Color.bambooTint.opacity(0.95))
            Leaf(from: CGPoint(x: 0.04, y: 0.53), to: CGPoint(x: 0.76, y: 0.86)).fill(Color.bambooTint.opacity(0.7))
        }
        .frame(width: Self.width)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Pointed at both ends, widest nearer the stalk. The points are parts of the frame.
    private struct Leaf: Shape {
        let from: CGPoint, to: CGPoint
        func path(in rect: CGRect) -> Path {
            let a = CGPoint(x: rect.minX + from.x * rect.width, y: rect.minY + from.y * rect.height)
            let b = CGPoint(x: rect.minX + to.x * rect.width, y: rect.minY + to.y * rect.height)
            let dx = b.x - a.x, dy = b.y - a.y
            func side(_ s: CGFloat) -> CGPoint { CGPoint(x: a.x + dx * 0.4 - dy * 0.42 * s, y: a.y + dy * 0.4 + dx * 0.42 * s) }
            var p = Path()
            p.move(to: a)
            p.addQuadCurve(to: b, control: side(1))
            p.addQuadCurve(to: a, control: side(-1))
            return p
        }
    }
}

/// The line between two arrows: the pointed right edge of an `ArrowSegment`.
private struct ArrowJoint: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.maxX - ArrowSegment.tip, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.maxX - ArrowSegment.tip, y: rect.maxY))
        return p
    }
}

/// One segment of the path: pointed on the right, notched on the left where the previous
/// segment's tip fits in. The first segment has a rounded left end instead.
struct ArrowSegment: Shape {
    static let tip: CGFloat = 9

    /// Fill of a folder piece. The 2 pt gap between pieces is the only separator, so the
    /// pieces must stand out from the toolbar glass: on light glass 6 % black barely showed
    /// the gap (David, 2026-12-06), hence the stronger light value.
    static func pieceFill(_ scheme: ColorScheme, hover: Bool) -> Color {
        scheme == .dark ? Color.primary.opacity(hover ? 0.13 : 0.06)
                        : Color.black.opacity(hover ? 0.17 : 0.11)
    }
    var notched = true

    func path(in rect: CGRect) -> Path {
        let t = Self.tip, r: CGFloat = 5
        var p = Path()
        if notched {
            p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        } else {
            p.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        }
        p.addLine(to: CGPoint(x: rect.maxX - t, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.maxX - t, y: rect.maxY))
        if notched {
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX + t, y: rect.midY))
        } else {
            p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
            p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r), control: CGPoint(x: rect.minX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
            p.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        }
        p.closeSubpath()
        return p
    }
}
