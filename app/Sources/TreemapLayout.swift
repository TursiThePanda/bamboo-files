import Foundation
import CoreGraphics

/// A piece inside a card: a direct item of the card's folder.
struct TreemapTile: Equatable, Sendable {
    var name: String
    var allocated: Int64
    var rect: CGRect
    var isSmallerItems: Bool
    var items: Int
    var isDirectory: Bool
    /// Names from the folder shown down to this item. For "smaller items" the folder they are in.
    var path: [String]
}

/// One item of the folder shown: a card with a header (the name and size) and, for a folder, its
/// direct contents as pieces.
struct TreemapCard: Equatable, Sendable {
    var name: String
    var allocated: Int64
    var rect: CGRect
    /// Where the header is drawn; empty when the card is too small for one.
    var header: CGRect = .zero
    /// Position in the fixed colour order; nil is grey ("smaller items" and everything after the seventh).
    var colorIndex: Int?
    var isSmallerItems: Bool
    var items: Int
    var isDirectory: Bool
    /// Names from the folder shown; for "smaller items" empty (they belong to the folder shown).
    var path: [String]
    var tiles: [TreemapTile] = []
    var fileCount = 0
    var folderCount = 0
}

enum TreemapMetrics {
    /// Space between two cards, between two pieces of a card, and the header's height.
    static let cardGap: CGFloat = 4
    static let pieceGap: CGFloat = 2
    static let headerHeight: CGFloat = 26
    static let cardRadius: CGFloat = 8
    static let pieceRadius: CGFloat = 4
    /// Room between a card's edge and its pieces (sides and bottom).
    static let cardPadding: CGFloat = 2
    /// The first this many items have a colour of their own, the rest are grey.
    static let colorCount = 7
}

/// What is under a point of the map.
enum TreemapHit: Equatable {
    case card(Int)
    case header(Int)
    case tile(card: Int, tile: Int)
}

extension DiskNode {
    /// The folder or file at a path of names below this node; nil if it is not (or no longer) there.
    func node(at path: [String]) -> DiskNode? {
        var node = self
        for name in path {
            guard let next = node.children.first(where: { !$0.isSmallerItems && $0.name == name }) else { return nil }
            node = next
        }
        return node
    }
}

enum TreemapLayout {
    /// Squarified treemap (Bruls, Huizing, van Wijk): one rectangle per size, areas proportional
    /// to the sizes, together filling `rect`, none overlapping, kept as close to square as the
    /// sizes allow. Largest first from the top left, unless `keepOrder` places them in the order
    /// of `sizes` (the space map keeps "smaller items" last however big it is). Sizes that are
    /// zero, negative or not finite get an empty rectangle at the corner of `rect`. An empty or
    /// non-finite `rect` gives all empty rectangles.
    static func squarify(_ sizes: [Double], in rect: CGRect, keepOrder: Bool = false) -> [CGRect] {
        let empty = CGRect(x: rect.minX.isFinite ? rect.minX : 0, y: rect.minY.isFinite ? rect.minY : 0, width: 0, height: 0)
        var result = [CGRect](repeating: empty, count: sizes.count)
        guard rect.width.isFinite, rect.height.isFinite, rect.width > 0, rect.height > 0 else { return result }
        let positive = sizes.indices.filter { sizes[$0].isFinite && sizes[$0] > 0 }
        let order = keepOrder ? positive : positive.sorted { sizes[$0] > sizes[$1] }
        let total = order.reduce(0.0) { $0 + sizes[$1] }
        guard total > 0, total.isFinite else { return result }
        let scale = Double(rect.width) * Double(rect.height) / total
        let areas = order.map { sizes[$0] * scale }

        var free = rect
        var start = 0
        while start < order.count {
            let side = Double(min(free.width, free.height))
            var end = start + 1
            var sum = areas[start]
            var big = areas[start], small = areas[start]
            var worst = worstRatio(big: big, small: small, sum: sum, side: side)
            while end < order.count {
                let nextSum = sum + areas[end]
                let nextBig = max(big, areas[end]), nextSmall = min(small, areas[end])
                let next = worstRatio(big: nextBig, small: nextSmall, sum: nextSum, side: side)
                if next > worst { break }
                worst = next; sum = nextSum; big = nextBig; small = nextSmall; end += 1
            }
            let last = end == order.count
            // The row is a strip along the shorter side of what is left.
            if free.width >= free.height {
                let w = last ? free.width : CGFloat(sum / Double(free.height))
                var y = free.minY
                for k in start..<end {
                    let h = k == end - 1 ? free.maxY - y : CGFloat(areas[k] / sum) * free.height
                    result[order[k]] = CGRect(x: free.minX, y: y, width: w, height: max(0, h))
                    y += h
                }
                free = CGRect(x: free.minX + w, y: free.minY, width: max(0, free.width - w), height: free.height)
            } else {
                let h = last ? free.height : CGFloat(sum / Double(free.width))
                var x = free.minX
                for k in start..<end {
                    let w = k == end - 1 ? free.maxX - x : CGFloat(areas[k] / sum) * free.width
                    result[order[k]] = CGRect(x: x, y: free.minY, width: max(0, w), height: h)
                    x += w
                }
                free = CGRect(x: free.minX, y: free.minY + h, width: free.width, height: max(0, free.height - h))
            }
            start = end
        }
        return result
    }

    /// Worst aspect ratio in a row laid along a side of the given length, from the row's biggest and
    /// smallest area and their sum.
    private static func worstRatio(big: Double, small: Double, sum: Double, side: Double) -> Double {
        guard small > 0, side > 0 else { return .infinity }
        let s2 = side * side, sum2 = sum * sum
        return max(s2 * big / sum2, sum2 / (s2 * small))
    }

    /// The items of a folder as the space map lists and draws them: largest first, ties by name,
    /// and the "smaller items" aggregate always last.
    static func ordered(_ nodes: [DiskNode]) -> [DiskNode] {
        nodes.filter { !$0.isSmallerItems }.sorted { $0.allocated != $1.allocated ? $0.allocated > $1.allocated : $0.name < $1.name }
            + nodes.filter(\.isSmallerItems)
    }

    /// The colour of each of `items` (already in the order of `ordered`): the first items with a size
    /// take the fixed colours in turn, the rest and "smaller items" are grey (nil). Whether an item
    /// fits on the map does not matter, so the map and the list agree.
    static func colorIndexes(_ items: [DiskNode]) -> [Int?] {
        var next = 0
        return items.map { node in
            guard !node.isSmallerItems, node.allocated > 0 else { return nil }
            defer { next += 1 }
            return next < TreemapMetrics.colorCount ? next : nil
        }
    }

    /// Rectangles with whole-point edges and `gap` points between neighbours (half of it to the
    /// edge of `area`). Neighbours share the same rounded edge before the gap is cut out, so the
    /// gaps are equal everywhere. Items too small to keep a point get an empty rectangle.
    private static func snapped(_ sizes: [Double], in area: CGRect, gap: CGFloat) -> [CGRect] {
        squarify(sizes, in: area, keepOrder: true).map { r in
            guard r.width > 0, r.height > 0 else { return .zero }
            let x0 = r.minX.rounded(), y0 = r.minY.rounded(), x1 = r.maxX.rounded(), y1 = r.maxY.rounded()
            let out = CGRect(x: x0 + gap / 2, y: y0 + gap / 2, width: x1 - x0 - gap, height: y1 - y0 - gap)
            return out.width >= 1 && out.height >= 1 ? out : .zero
        }
    }

    /// The cards of a folder: one per item, in the order of `ordered`, each folder with its direct
    /// contents as pieces inside. Two levels, never deeper: what is below shows after the folder is
    /// opened. `rect` should have whole-point edges.
    static func cards(for folder: DiskNode, in rect: CGRect) -> [TreemapCard] {
        let items = ordered(folder.children)
        let rects = snapped(items.map { Double(max(0, $0.allocated)) }, in: rect, gap: TreemapMetrics.cardGap)
        var out: [TreemapCard] = []
        let colors = colorIndexes(items)
        for (k, (node, r)) in zip(items, rects).enumerated() {
            let color = colors[k]
            guard !r.isEmpty else { continue }
            var card = TreemapCard(name: node.name, allocated: node.allocated, rect: r, colorIndex: color,
                                   isSmallerItems: node.isSmallerItems, items: node.items, isDirectory: node.isDirectory,
                                   path: node.isSmallerItems ? [] : [node.name])
            for child in node.children {
                if child.isSmallerItems { card.fileCount += child.items }
                else if child.isDirectory { card.folderCount += 1 }
                else { card.fileCount += 1 }
            }
            let header = TreemapMetrics.headerHeight
            if r.width >= 44, r.height >= header { card.header = CGRect(x: r.minX, y: r.minY, width: r.width, height: header) }
            if node.isDirectory, !node.isSmallerItems, !node.children.isEmpty, r.width >= 36, r.height >= header + 14 {
                let pad = TreemapMetrics.cardPadding
                let area = CGRect(x: r.minX + pad, y: r.minY + header, width: r.width - 2 * pad, height: r.height - header - pad)
                let kids = ordered(node.children)
                let rects = snapped(kids.map { Double(max(0, $0.allocated)) }, in: area, gap: TreemapMetrics.pieceGap)
                for (child, cr) in zip(kids, rects) where !cr.isEmpty {
                    card.tiles.append(TreemapTile(name: child.name, allocated: child.allocated, rect: cr,
                                                  isSmallerItems: child.isSmallerItems, items: child.items,
                                                  isDirectory: child.isDirectory,
                                                  path: child.isSmallerItems ? [node.name] : [node.name, child.name]))
                }
            }
            out.append(card)
        }
        return out
    }

    /// What is under a point: a piece, else a card's header, else the card.
    static func hit(_ cards: [TreemapCard], at point: CGPoint) -> TreemapHit? {
        guard let c = cards.firstIndex(where: { $0.rect.contains(point) }) else { return nil }
        if let t = cards[c].tiles.firstIndex(where: { $0.rect.contains(point) }) { return .tile(card: c, tile: t) }
        if cards[c].header.contains(point) { return .header(c) }
        return .card(c)
    }
}
