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

// keepOrder places the rectangles in the order given, even when a later one is the biggest.
let ordered: [Double] = [10, 5, 3, 40]
rects = TreemapLayout.squarify(ordered, in: box, keepOrder: true)
check(zip(ordered, rects).allSatisfy { abs(area($1) / area(box) - $0 / 58) < 1e-6 } && noOverlap(rects) && inside(rects, box), "keepOrder: areas follow the sizes, no overlap")
check(rects[3].maxX >= rects[0].maxX || rects[3].maxY >= rects[0].maxY, "keepOrder: the big last item is placed after the first one")

// Cards from a tree.
func file(_ n: String, _ size: Int64) -> DiskNode { DiskNode(name: n, allocated: size, isDirectory: false) }
let tree = DiskNode(name: "root", allocated: 1000, isDirectory: true, children: [
    file("x.zip", 100),
    DiskNode(name: "", allocated: 150, isDirectory: false, isSmallerItems: true, items: 40),
    file("movie.mp4", 400),
    DiskNode(name: "link", allocated: 0, isDirectory: false, isHardLink: true),
    DiskNode(name: "docs", allocated: 350, isDirectory: true, children: [
        file("b.txt", 100),
        DiskNode(name: "deep", allocated: 200, isDirectory: true, children: [file("c.bin", 200)]),
        DiskNode(name: "", allocated: 50, isDirectory: false, isSmallerItems: true, items: 7),
    ]),
])
let wide = CGRect(x: 0, y: 0, width: 600, height: 400)
let cards = TreemapLayout.cards(for: tree, in: wide)
check(cards.map(\.name) == ["movie.mp4", "docs", "x.zip", ""], "cards: largest first, smaller items last even though it is bigger than x.zip (\(cards.map(\.name)))")
check(TreemapLayout.ordered(tree.children).map(\.name) == ["movie.mp4", "docs", "x.zip", "link", ""], "ordered: the list order, smaller items last")
check(cards.last?.isSmallerItems == true && cards.last?.colorIndex == nil && cards.last?.path == [], "smaller items: grey, no path")
check(cards.prefix(3).map(\.colorIndex) == [0, 1, 2], "the first items have the colours in a fixed order")
check(noOverlap(cards.map(\.rect)) && inside(cards.map(\.rect), wide), "cards: no overlap, inside")

let docs = cards[1]
check(docs.tiles.map(\.name) == ["deep", "b.txt", ""], "a folder card holds its direct contents only: \(docs.tiles.map(\.name))")
check(docs.tiles.allSatisfy { !$0.rect.isEmpty && docs.rect.contains($0.rect) }, "pieces lie inside their card")
check(docs.tiles.allSatisfy { $0.rect.minY >= docs.header.maxY }, "pieces lie below the header")
check(noOverlap(docs.tiles.map(\.rect)), "pieces do not overlap")
check(docs.tiles.first { $0.name == "deep" }?.path == ["docs", "deep"] && docs.tiles.first { $0.isSmallerItems }?.path == ["docs"], "a piece knows its path; smaller items the folder they are in")
check(docs.fileCount == 1 + 7 && docs.folderCount == 1, "a card counts the files and folders it holds")
check(cards[0].tiles.isEmpty && cards[0].header.height == TreemapMetrics.headerHeight, "a file card has a header and no pieces")
check(cards.allSatisfy { $0.tiles.allSatisfy { $0.path.count <= 2 } }, "at most two levels")

// Whole points everywhere, the same gaps.
func whole(_ r: CGRect) -> Bool { [r.minX, r.minY, r.width, r.height].allSatisfy { $0 == $0.rounded() } }
let odd = CGRect(x: 0, y: 0, width: 641, height: 437)
let oddCards = TreemapLayout.cards(for: tree, in: odd)
check(oddCards.allSatisfy { whole($0.rect) && whole($0.header) && $0.tiles.allSatisfy { whole($0.rect) } }, "all coordinates are whole points")
func gapsOK(_ rs: [CGRect], _ gap: CGFloat) -> Bool {
    // Two rectangles that touch along a side (after the gap is added) are exactly `gap` apart there.
    for i in rs.indices { for j in rs.indices where j > i {
        let a = rs[i], b = rs[j]
        let overlapY = min(a.maxY, b.maxY) - max(a.minY, b.minY), overlapX = min(a.maxX, b.maxX) - max(a.minX, b.minX)
        if overlapY > 0 { let d = max(b.minX - a.maxX, a.minX - b.maxX); if d >= 0 && d < gap + 0.5 && d != gap { return false } }
        if overlapX > 0 { let d = max(b.minY - a.maxY, a.minY - b.maxY); if d >= 0 && d < gap + 0.5 && d != gap { return false } }
    } }
    return true
}
check(gapsOK(oddCards.map(\.rect), TreemapMetrics.cardGap), "cards are 4 points apart")
check(oddCards.allSatisfy { gapsOK($0.tiles.map(\.rect), TreemapMetrics.pieceGap) }, "pieces are 2 points apart")

// More than seven items: the rest are grey.
let crowd = DiskNode(name: "c", allocated: 10_000, isDirectory: true, children: (0..<12).map { file("f\($0)", Int64(1000 - $0 * 10)) })
let crowdCards = TreemapLayout.cards(for: crowd, in: wide)
check(crowdCards.count == 12 && crowdCards.prefix(7).allSatisfy { $0.colorIndex != nil } && crowdCards.dropFirst(7).allSatisfy { $0.colorIndex == nil }, "only the first 7 get a colour")
check(crowdCards.map(\.name) == (0..<12).map { "f\($0)" }, "cards follow the size order")

// Hit testing.
let probe = cards[1]
let pc = CGPoint(x: probe.header.midX, y: probe.header.midY)
check(TreemapLayout.hit(cards, at: pc) == .header(1), "a point in the header finds the header")
if let t = probe.tiles.first {
    check(TreemapLayout.hit(cards, at: CGPoint(x: t.rect.midX, y: t.rect.midY)) == .tile(card: 1, tile: 0), "a point in a piece finds the piece")
    let gapPoint = CGPoint(x: t.rect.minX - 0.5, y: t.rect.midY)
    check(TreemapLayout.hit(cards, at: gapPoint) == .card(1), "a point between pieces finds the card")
}
check(TreemapLayout.hit(cards, at: CGPoint(x: cards[0].rect.midX, y: cards[0].rect.maxY - 2)) == .card(0), "a point in a file card below the header finds the card")
check(TreemapLayout.hit(cards, at: CGPoint(x: -5, y: -5)) == nil, "a point outside finds nothing")
check(TreemapLayout.hit(cards, at: CGPoint(x: cards[0].rect.maxX + 1, y: cards[0].rect.minY - 1)) == nil, "the gap between cards finds nothing")

// The same point over the cards of a big folder and then of a small one (what the bubble does
// after the folder changed): the hit is found again from the point, valid or nil, never an old index.
let bigFolder = DiskNode(name: "big", allocated: 9000, isDirectory: true, children: (0..<9).map { file("f\($0)", Int64(1000 - $0)) })
let smallFolder = DiskNode(name: "small", allocated: 300, isDirectory: true, children: [file("a", 200), file("b", 100)])
let bigCards = TreemapLayout.cards(for: bigFolder, in: wide)
let smallCards = TreemapLayout.cards(for: smallFolder, in: wide)
func valid(_ hit: TreemapHit?, _ cs: [TreemapCard]) -> Bool {
    switch hit {
    case nil: return true
    case .card(let c)?, .header(let c)?: return cs.indices.contains(c)
    case .tile(let c, let t)?: return cs.indices.contains(c) && cs[c].tiles.indices.contains(t)
    }
}
var samePointValid = true
for x in stride(from: 1.0, to: 600.0, by: 17.0) {
    for y in stride(from: 1.0, to: 400.0, by: 13.0) {
        let p = CGPoint(x: x, y: y)
        if !valid(TreemapLayout.hit(bigCards, at: p), bigCards) || !valid(TreemapLayout.hit(smallCards, at: p), smallCards) { samePointValid = false }
    }
}
check(bigCards.count == 9 && smallCards.count == 2, "big and small folder have 9 and 2 cards")
check(samePointValid, "the same point over big and then small cards gives a valid hit or nil")
let lastBig = bigCards[8]
let atLastBig = CGPoint(x: lastBig.rect.midX, y: lastBig.rect.midY)
check(TreemapLayout.hit(bigCards, at: atLastBig) != nil, "a point in the 9th card of the big folder hits it")
check(valid(TreemapLayout.hit(smallCards, at: atLastBig), smallCards), "the same point in the small folder is a valid hit or nil")

// Small cards.
let tiny = TreemapLayout.cards(for: tree, in: CGRect(x: 0, y: 0, width: 60, height: 40))
check(tiny.allSatisfy { $0.tiles.isEmpty || $0.rect.height >= TreemapMetrics.headerHeight + 14 }, "a card too small has no pieces")
check(tiny.allSatisfy { noOverlap($0.tiles.map(\.rect)) && inside($0.tiles.map(\.rect), $0.rect) }, "small cards: pieces inside")
check(TreemapLayout.cards(for: tree, in: CGRect(x: 0, y: 0, width: 0, height: 0)).isEmpty, "empty box: no cards")
check(TreemapLayout.cards(for: DiskNode(name: "empty", allocated: 0, isDirectory: true), in: wide).isEmpty, "empty folder: no cards")
check(tree.node(at: ["docs", "b.txt"])?.allocated == 100 && tree.node(at: []) == tree && tree.node(at: ["nope"]) == nil, "node(at:) finds items by path")

// Colours count the same for the map and the list: items without size or too small to show still take their turn.
let mixed = DiskNode(name: "m", allocated: 100_000, isDirectory: true,
                     children: [file("zero", 0)] + (0..<9).map { file("g\($0)", Int64(90_000 - $0 * 10_000)) } + [file("dust", 1)])
let mixedItems = TreemapLayout.ordered(mixed.children)
let mixedColors = TreemapLayout.colorIndexes(mixedItems)
check(zip(mixedItems, mixedColors).filter { $0.0.allocated > 0 }.map(\.1).prefix(7).elementsEqual((0..<7).map { Optional($0) }), "colours go to the first 7 items with a size")
check(zip(mixedItems, mixedColors).allSatisfy { $0.0.allocated > 0 || $0.1 == nil }, "an item without size takes no colour")
let mixedCards = TreemapLayout.cards(for: mixed, in: CGRect(x: 0, y: 0, width: 120, height: 60))
let colorByName = Dictionary(uniqueKeysWithValues: zip(mixedItems.map(\.name), mixedColors))
check(mixedCards.count < mixedItems.count && mixedCards.allSatisfy { colorByName[$0.name] == Optional($0.colorIndex) }, "cards that fit keep the colour the list gives them, whatever did not fit")

if failures > 0 { print("\(failures) failed"); exit(1) }
print("all treemap tests passed")
