import SwiftUI

extension SpaceGroup {
    var color: Color {
        switch self {
        case .media: return .pink
        case .documents: return .blue
        case .apps: return .green
        case .archives: return .orange
        case .other: return .gray
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .media: return "Media"
        case .documents: return "Documents"
        case .apps: return "Apps"
        case .archives: return "Archives"
        case .other: return "Other"
        }
    }
}

/// The space map: one Canvas with a rectangle per file or folder, area = what it takes on disk,
/// colour = kind of file, name and size written where they fit.
struct SpaceMapView: View {
    let tree: DiskTree

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                let tiles = TreemapLayout.tiles(for: tree.root, in: CGRect(origin: .zero, size: geo.size))
                Canvas { context, _ in
                    for tile in tiles { draw(tile, in: &context) }
                }
            }
            .accessibilityLabel(Text("Space map of \(tree.root.name)"))
            legend
        }
    }

    private var legend: some View {
        HStack(spacing: 12) {
            ForEach(SpaceGroup.allCases, id: \.self) { group in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2).fill(group.color).frame(width: 10, height: 10)
                    Text(group.title).font(.caption)
                }
            }
            Spacer()
        }
    }

    private func draw(_ tile: TreemapTile, in context: inout GraphicsContext) {
        let r = tile.rect.insetBy(dx: 0.5, dy: 0.5)
        guard r.width > 0, r.height > 0 else { return }
        let fill = tile.isSmallerItems ? Color.gray.opacity(0.35) : tile.group.color.opacity(0.75)
        context.fill(Path(r), with: .color(fill))
        guard r.width >= 60, r.height >= 28 else { return }
        let name = tile.isSmallerItems ? String(localized: "Smaller items (\(tile.items))") : tile.name
        let size = ByteCountFormatter.string(fromByteCount: tile.allocated, countStyle: .file)
        let text = Text("\(name)\n\(size)").font(.caption).foregroundColor(.white)
        var clipped = context
        clipped.clip(to: Path(r.insetBy(dx: 3, dy: 2)))
        clipped.draw(clipped.resolve(text), at: CGPoint(x: r.minX + 4, y: r.minY + 3), anchor: .topLeading)
    }
}
