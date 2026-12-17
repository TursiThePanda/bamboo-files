import Foundation
import CoreGraphics
import UniformTypeIdentifiers

/// Kinds of files the space map colours differently.
enum SpaceGroup: CaseIterable, Sendable {
    case media, documents, apps, archives, other

    /// The common extensions, answered without asking the system (quick for a million files, and the same everywhere).
    private static let byExtension: [String: SpaceGroup] = {
        var m: [String: SpaceGroup] = [:]
        for e in "jpg jpeg png gif heic heif tif tiff bmp webp raw cr2 nef arw dng psd svg mp4 m4v mov avi mkv webm mpg mpeg wmv flv mp3 m4a aac wav aiff aif flac ogg opus wma".split(separator: " ") { m[String(e)] = .media }
        for e in "pdf txt rtf rtfd md doc docx odt xls xlsx ods csv numbers pages key ppt pptx odp epub html htm xml json".split(separator: " ") { m[String(e)] = .documents }
        for e in "app exe dll dylib framework pkg msi bundle appex xpc".split(separator: " ") { m[String(e)] = .apps }
        for e in "zip gz tgz bz2 xz 7z rar tar dmg iso sparseimage sparsebundle cpio zst lz".split(separator: " ") { m[String(e)] = .archives }
        return m
    }()

    /// Group of a file by its name's extension. Folders and unknown extensions are `other`.
    static func of(fileName: String) -> SpaceGroup {
        let ext = (fileName as NSString).pathExtension.lowercased()
        if ext.isEmpty { return .other }
        if let known = byExtension[ext] { return known }
        guard let type = UTType(filenameExtension: ext) else { return .other }
        if type.conforms(to: .archive) || type.conforms(to: .diskImage) { return .archives }
        if type.conforms(to: .image) || type.conforms(to: .audiovisualContent) { return .media }
        if type.conforms(to: .application) || type.conforms(to: .executable) || type.conforms(to: .applicationBundle) { return .apps }
        if type.conforms(to: .text) || type.conforms(to: .pdf) || type.conforms(to: .spreadsheet)
            || type.conforms(to: .presentation) || type.conforms(to: .content) { return .documents }
        return .other
    }
}

/// One rectangle of the space map.
struct TreemapTile: Equatable, Sendable {
    var name: String
    var allocated: Int64
    var rect: CGRect
    /// 0 for the top level.
    var depth: Int
    var group: SpaceGroup
    var isSmallerItems: Bool
    var items: Int
    var isDirectory = false
    /// Names from the folder that was laid out down to this tile; empty for "smaller items".
    var path: [String] = []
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
    /// Squarified treemap (Bruls, Huizing, van Wijk): one rectangle per size, in the order of `sizes`,
    /// areas proportional to the sizes, together filling `rect`, none overlapping, kept as close to
    /// square as the sizes allow. Sizes that are zero, negative or not finite get an empty rectangle
    /// at the corner of `rect`. An empty or non-finite `rect` gives all empty rectangles.
    static func squarify(_ sizes: [Double], in rect: CGRect) -> [CGRect] {
        let empty = CGRect(x: rect.minX.isFinite ? rect.minX : 0, y: rect.minY.isFinite ? rect.minY : 0, width: 0, height: 0)
        var result = [CGRect](repeating: empty, count: sizes.count)
        guard rect.width.isFinite, rect.height.isFinite, rect.width > 0, rect.height > 0 else { return result }
        let order = sizes.indices.filter { sizes[$0].isFinite && sizes[$0] > 0 }.sorted { sizes[$0] > sizes[$1] }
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
            var worst = worstRatio(big: areas[start], small: areas[start], sum: sum, side: side)
            while end < order.count {
                let nextSum = sum + areas[end]
                let next = worstRatio(big: areas[start], small: areas[end], sum: nextSum, side: side)
                if next > worst { break }
                worst = next; sum = nextSum; end += 1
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
    /// smallest area and their sum (rows are filled in descending order, so both are known at once).
    private static func worstRatio(big: Double, small: Double, sum: Double, side: Double) -> Double {
        guard small > 0, side > 0 else { return .infinity }
        let s2 = side * side, sum2 = sum * sum
        return max(s2 * big / sum2, sum2 / (s2 * small))
    }

    /// Tiles for a scanned tree: each folder's children are laid out inside the folder's rectangle
    /// (a thin margin shows the folder borders), down to `maxDepth` levels
    /// or until a rectangle is too small to divide. Only the tiles to draw are returned: files,
    /// "smaller items", and folders that are not divided further.
    static func tiles(for root: DiskNode, in rect: CGRect, maxDepth: Int = 6, minSide: CGFloat = 4) -> [TreemapTile] {
        var out: [TreemapTile] = []
        func place(_ children: [DiskNode], in area: CGRect, depth: Int, path: [String]) {
            let rects = squarify(children.map { Double(max(0, $0.allocated)) }, in: area)
            for (node, r) in zip(children, rects) where r.width > 0 && r.height > 0 {
                let divisible = node.isDirectory && !node.children.isEmpty && depth + 1 < maxDepth
                let inner = r.insetBy(dx: 1.5, dy: 1.5)
                if divisible, inner.width >= minSide, inner.height >= minSide {
                    place(node.children, in: inner, depth: depth + 1, path: path + [node.name])
                } else {
                    out.append(TreemapTile(name: node.name, allocated: node.allocated, rect: r, depth: depth,
                                           group: node.isDirectory ? .other : .of(fileName: node.name),
                                           isSmallerItems: node.isSmallerItems, items: node.items, isDirectory: node.isDirectory,
                                           path: node.isSmallerItems ? [] : path + [node.name]))
                }
            }
        }
        place(root.children, in: rect, depth: 0, path: [])
        return out
    }
}
