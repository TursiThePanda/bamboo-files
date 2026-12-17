import Foundation
import CoreGraphics

// Run with scripts/test.sh. Compiled together with app/Sources/TreemapLayout.swift and DiskTree.swift.

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

let box = CGRect(x: 10, y: 20, width: 400, height: 300)

func noOverlap(_ rects: [CGRect]) -> Bool {
    let real = rects.filter { $0.width > 0 && $0.height > 0 }
    for i in real.indices {
        for j in real.indices where j > i {
            let s = real[i].insetBy(dx: 1e-6, dy: 1e-6).intersection(real[j].insetBy(dx: 1e-6, dy: 1e-6))
            if !s.isNull && s.width > 0 && s.height > 0 { return false }
        }
    }
    return true
}
func inside(_ rects: [CGRect], _ outer: CGRect) -> Bool {
    rects.allSatisfy { $0.isEmpty || outer.insetBy(dx: -1e-6, dy: -1e-6).contains($0) }
}
func area(_ r: CGRect) -> Double { Double(r.width) * Double(r.height) }

// Areas follow the sizes and fill the box.
let sizes: [Double] = [600, 600, 400, 300, 200, 100, 50, 5, 5, 1]
var rects = TreemapLayout.squarify(sizes, in: box)
check(rects.count == sizes.count, "one rectangle per size")
check(abs(rects.reduce(0) { $0 + area($1) } - area(box)) < 1e-3, "areas add up to the box")
let total = sizes.reduce(0, +)
check(zip(sizes, rects).allSatisfy { abs(area($1) / area(box) - $0 / total) < 1e-6 }, "each area is proportional to its size")
check(noOverlap(rects), "no rectangles overlap")
check(inside(rects, box), "all rectangles are inside the box")

// The order of the input is kept, whatever the order of the sizes.
let shuffled: [Double] = [5, 600, 1, 300, 600]
rects = TreemapLayout.squarify(shuffled, in: box)
let t2 = shuffled.reduce(0, +)
check(zip(shuffled, rects).allSatisfy { abs(area($1) / area(box) - $0 / t2) < 1e-6 }, "unsorted input: areas match their own sizes")
check(noOverlap(rects) && inside(rects, box), "unsorted input: no overlap, inside")

// Squarified rectangles stay reasonably square.
let even = TreemapLayout.squarify(Array(repeating: 1.0, count: 16), in: CGRect(x: 0, y: 0, width: 400, height: 400))
check(even.allSatisfy { abs($0.width - 100) < 1e-6 && abs($0.height - 100) < 1e-6 }, "16 equal items in a square make a 4x4 grid")
let worstAspect = TreemapLayout.squarify([8, 6, 5, 4, 3, 3, 2, 2], in: box).map { max($0.width / $0.height, $0.height / $0.width) }.max() ?? 99
check(worstAspect < 3, "aspect ratios stay small (\(worstAspect))")

// Zero, negative, tiny, not finite.
rects = TreemapLayout.squarify([0, 100, -5, 50, .nan, .infinity, 0.0000001, 0], in: box)
check(rects.count == 8, "odd sizes: one rectangle each")
check([0, 2, 4, 5, 7].allSatisfy { rects[$0].isEmpty }, "zero, negative and non-finite sizes get empty rectangles")
check(rects[1].width > 0 && rects[3].width > 0, "positive sizes get area")
check(abs(rects[1].width * rects[1].height + rects[3].width * rects[3].height + rects[6].width * rects[6].height - area(box)) < 1e-3, "the rest fills the box")
check(noOverlap(rects) && inside(rects, box), "odd sizes: no overlap, inside")
check(rects.allSatisfy { $0.origin.x.isFinite && $0.origin.y.isFinite && $0.width.isFinite && $0.height.isFinite }, "odd sizes: all numbers finite")

check(TreemapLayout.squarify([], in: box).isEmpty, "no sizes: no rectangles")
check(TreemapLayout.squarify([0, 0, 0], in: box).allSatisfy { $0.isEmpty }, "all zero: all empty")
check(TreemapLayout.squarify([7], in: box) == [box], "a single item fills the box")
check(TreemapLayout.squarify([1, 2], in: CGRect(x: 0, y: 0, width: 0, height: 100)).allSatisfy { $0.isEmpty }, "zero-width box: all empty")
check(TreemapLayout.squarify([1, 2], in: CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 5)).allSatisfy { $0.isEmpty }, "infinite box: all empty")

// Many items with huge differences: nothing breaks.
let big = CGRect(x: 0, y: 0, width: 800, height: 600)
let many = (0..<2000).map { $0 % 50 == 0 ? 0 : 1_000_000_000_000 / Double($0 + 1) }
rects = TreemapLayout.squarify(many, in: big)
check(rects.count == many.count && inside(rects, big), "2000 items with huge differences stay inside")
check(abs(rects.reduce(0) { $0 + area($1) } - 480_000) < 1, "2000 items: areas add up")
let thin = TreemapLayout.squarify([1, 1], in: CGRect(x: 0, y: 0, width: 1000, height: 0.5))
check(abs(area(thin[0]) + area(thin[1]) - 500) < 1e-6 && noOverlap(thin), "very thin box works")

// Tiles from a tree.
let tree = DiskNode(name: "root", allocated: 1000, isDirectory: true, children: [
    DiskNode(name: "movie.mp4", allocated: 500, isDirectory: false),
    DiskNode(name: "docs", allocated: 300, isDirectory: true, children: [
        DiskNode(name: "a.pdf", allocated: 200, isDirectory: false),
        DiskNode(name: "b.txt", allocated: 100, isDirectory: false),
    ]),
    DiskNode(name: "x.zip", allocated: 100, isDirectory: false),
    DiskNode(name: "link", allocated: 0, isDirectory: false, isHardLink: true),
    DiskNode(name: "", allocated: 100, isDirectory: false, isSmallerItems: true, items: 40),
])
let tiles = TreemapLayout.tiles(for: tree, in: box)
let names = Set(tiles.map(\.name))
check(names == ["movie.mp4", "a.pdf", "b.txt", "x.zip", ""], "tiles are the files and smaller items, not the divided folder or empty items (\(names))")
check(noOverlap(tiles.map(\.rect)) && inside(tiles.map(\.rect), box), "tiles: no overlap, inside")
check(tiles.first { $0.name == "movie.mp4" }?.group == .media, "mp4 is media")
check(tiles.first { $0.name == "a.pdf" }?.group == .documents, "pdf is documents")
check(tiles.first { $0.name == "x.zip" }?.group == .archives, "zip is archives")
check(SpaceGroup.of(fileName: "Safari.app") == .apps, "app is apps")
check(SpaceGroup.of(fileName: "noextension") == .other && SpaceGroup.of(fileName: "x.qwertyzz") == .other, "unknown is other")
check(tiles.first { $0.isSmallerItems }?.items == 40, "smaller items keep their count")
check(TreemapLayout.tiles(for: tree, in: box, maxDepth: 1).contains { $0.name == "docs" }, "depth limit keeps a folder as one tile")
check(tiles.first { $0.name == "a.pdf" }?.path == ["docs", "a.pdf"], "a tile knows its path")
check(tiles.first { $0.isSmallerItems }?.path == [], "smaller items have no path")
check(tree.node(at: ["docs", "b.txt"])?.allocated == 100 && tree.node(at: []) == tree && tree.node(at: ["nope"]) == nil, "node(at:) finds items by path")
check(tiles.first { $0.name == "docs" } == nil && TreemapLayout.tiles(for: tree, in: box, maxDepth: 1).first { $0.name == "docs" }?.isDirectory == true, "a folder tile is marked as a folder")
check(TreemapLayout.tiles(for: tree, in: CGRect(x: 0, y: 0, width: 0, height: 0)).isEmpty, "empty box: no tiles")
check(TreemapLayout.tiles(for: DiskNode(name: "empty", allocated: 0, isDirectory: true), in: box).isEmpty, "empty folder: no tiles")

if failures > 0 { print("\(failures) failed"); exit(1) }
print("all treemap tests passed")
