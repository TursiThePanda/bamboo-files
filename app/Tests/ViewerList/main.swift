import Foundation

// BAM-152: the image viewer's strip follows Undo and Redo of trash, rename and move.
nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok   \(what)" : "FAIL \(what)"); if !ok { failures += 1 } }

func u(_ name: String, in dir: String = "/pics") -> URL { URL(fileURLWithPath: "\(dir)/\(name)") }
func names(_ list: ViewerList) -> [String] { list.urls.map(\.lastPathComponent) }
let trash = "/Users/x/.Trash"

let a = u("a.jpg"), b = u("b.jpg"), c = u("c.jpg"), d = u("d.jpg")

// Trash b, undo it: b is back between a and c.
do {
    var list = ViewerList([a, b, c, d])
    list.remove(b)
    check(names(list) == ["a.jpg", "c.jpg", "d.jpg"], "trashed picture leaves the list")
    list.apply(from: u("b.jpg", in: trash), to: b)
    check(names(list) == ["a.jpg", "b.jpg", "c.jpg", "d.jpg"], "undo of a trash puts the picture back in its place")
    // Redo: it goes to the Trash again.
    list.apply(from: b, to: u("b.jpg", in: trash))
    check(names(list) == ["a.jpg", "c.jpg", "d.jpg"], "redo of a trash takes it out again")
    list.apply(from: u("b.jpg", in: trash), to: b)
    check(names(list) == ["a.jpg", "b.jpg", "c.jpg", "d.jpg"], "and a second undo brings it back")
}

// Several at once, in any order of the steps: first and last included.
do {
    var list = ViewerList([a, b, c, d])
    for url in [d, a, c] { list.remove(url) }
    check(names(list) == ["b.jpg"], "three trashed")
    for url in [c, d, a] { list.apply(from: u(url.lastPathComponent, in: trash), to: url) }
    check(names(list) == ["a.jpg", "b.jpg", "c.jpg", "d.jpg"], "undo of several puts all back in the folder's order")
}

// Rename b to x and undo, redo.
do {
    var list = ViewerList([a, b, c])
    let x = u("x.jpg")
    list.rename(b, to: x)
    check(names(list) == ["a.jpg", "x.jpg", "c.jpg"], "rename keeps the place")
    list.apply(from: x, to: b)
    check(names(list) == ["a.jpg", "b.jpg", "c.jpg"], "undo of a rename gives the old name back")
    list.apply(from: b, to: x)
    check(names(list) == ["a.jpg", "x.jpg", "c.jpg"], "redo of a rename gives the new name")
}

// Renamed, then trashed, then both undone (the trash first, then the rename).
do {
    var list = ViewerList([a, b, c])
    let x = u("x.jpg")
    list.rename(b, to: x)
    list.remove(x)
    list.apply(from: u("x.jpg", in: trash), to: x)
    check(names(list) == ["a.jpg", "x.jpg", "c.jpg"], "undo of a trash after a rename brings the new name")
    list.apply(from: x, to: b)
    check(names(list) == ["a.jpg", "b.jpg", "c.jpg"], "then undo of the rename brings the old one")
}

// A picture moved to another folder and back.
do {
    var list = ViewerList([a, b, c])
    list.remove(b)
    list.apply(from: u("b.jpg", in: "/other"), to: b)
    check(names(list) == ["a.jpg", "b.jpg", "c.jpg"], "undo of a move into another folder")
}

// Unrelated moves change nothing.
do {
    var list = ViewerList([a, b])
    list.apply(from: u("z.jpg"), to: u("y.jpg"))
    list.apply(from: u("z.jpg", in: trash), to: u("z.jpg"))
    check(names(list) == ["a.jpg", "b.jpg"], "moves of other files are ignored")
}

// A name that passes to another file: delete a, rename b to a.
do {
    var list = ViewerList([a, b, c])
    list.remove(a)
    list.rename(b, to: a)
    check(names(list) == ["a.jpg", "c.jpg"], "a name is in the strip once (delete a, rename b to a)")
    check(Set(list.urls).count == list.urls.count, "no address twice")
    // Undo the rename, then the trash.
    list.apply(from: a, to: b)
    check(names(list) == ["b.jpg", "c.jpg"], "undo of the rename: b has its name back")
    list.apply(from: u("a.jpg", in: trash), to: a)
    check(names(list) == ["a.jpg", "b.jpg", "c.jpg"], "undo of the trash: order as at the start")
    // And forward again.
    list.apply(from: a, to: u("a.jpg", in: trash))
    check(names(list) == ["b.jpg", "c.jpg"], "redo of the trash")
    list.apply(from: b, to: a)
    check(names(list) == ["a.jpg", "c.jpg"], "redo of the rename: b is a, in b's place")
    list.apply(from: a, to: b)
    list.apply(from: u("a.jpg", in: trash), to: a)
    check(names(list) == ["a.jpg", "b.jpg", "c.jpg"], "and a second undo gives the start again")
}

// The picture that came back is the one that left, even with the same name on a newer one.
do {
    var list = ViewerList([a, b, c])
    list.remove(a)
    list.rename(b, to: a)
    // The old a comes back while the new a is still there: it must not make a second a.
    list.apply(from: u("a.jpg", in: trash), to: a)
    check(names(list) == ["a.jpg", "c.jpg"], "a name taken by a picture of the strip is not given twice")
}

// A batch where names are exchanged (a -> b, b -> a): each picture is found by its old name.
do {
    var list = ViewerList([a, b, c])
    list.apply([(from: a, to: b), (from: b, to: a)])
    check(names(list) == ["b.jpg", "a.jpg", "c.jpg"], "swap in one batch: both keep their places, both names once")
    list.apply([(from: b, to: a), (from: a, to: b)])
    check(names(list) == ["a.jpg", "b.jpg", "c.jpg"], "undo of the swap: as at the start")
    list.apply([(from: a, to: b), (from: b, to: a)])
    check(names(list) == ["b.jpg", "a.jpg", "c.jpg"], "redo of the swap")
    // Through a third name, step by step (a -> t, b -> a, t -> b).
    var list2 = ViewerList([a, b, c])
    let t = u("t.jpg")
    list2.apply([(from: a, to: t), (from: b, to: a), (from: t, to: b)])
    check(names(list2) == ["b.jpg", "a.jpg", "c.jpg"], "a three step swap: each picture ends under its last name")
    check(Set(list2.urls).count == 3, "a three step swap has no name twice")
}

// The strip order after the pictures went and came back is the order at the start, for every
// order of undo.
do {
    var list = ViewerList([a, b, c, d])
    list.remove(b)
    list.remove(c)
    list.rename(d, to: b)
    list.rename(a, to: c)
    check(names(list) == ["c.jpg", "b.jpg"], "mixed: names handed on")
    list.apply(from: c, to: a)
    list.apply(from: b, to: d)
    list.apply(from: u("c.jpg", in: trash), to: c)
    list.apply(from: u("b.jpg", in: trash), to: b)
    check(names(list) == ["a.jpg", "b.jpg", "c.jpg", "d.jpg"], "mixed: all undone, the start")
}

// The window of the files trashed b and renamed a to b without telling the strip; Undo of the
// rename (b -> a) must not leave a twice.
do {
    var list = ViewerList([a, b])
    list.apply(from: b, to: a)
    check(names(list) == ["a.jpg"], "a stale place with the name that is now taken leaves the strip")
    check(Set(list.presentIDs).count == list.presentIDs.count && list.urls.count == 1, "no name twice after the stale place left")
    var list2 = ViewerList([a, b])
    list2.rename(a, to: b)
    check(list2.urls.count == 1, "rename onto a name of the strip leaves one place")
}

// The selected picture survives stale places (the window of the files changed the folder).
do {
    // [a, b, c]: a trashed in the window; the viewer shows c and renames it to a.
    var list = ViewerList([a, b, c])
    list.select(at: 2)
    list.rename(c, to: a)
    check(names(list) == ["b.jpg", "a.jpg"], "rename onto a stale name: no name twice")
    check(list.selectedIndex.map { list.urls[$0] } == a && list.selectedIndex == 1, "rename onto a stale name: the renamed picture stays selected")
    // [a, x, b]: viewing a; b trashed and a renamed to b in the window; Undo of that rename (b -> a).
    let x = u("x.jpg")
    var list2 = ViewerList([a, x, b])
    list2.select(at: 0)
    list2.apply(from: b, to: a)
    check(names(list2) == ["x.jpg", "a.jpg"], "undo with a stale selected place: the name stays once")
    check(list2.selectedIndex.map { list2.urls[$0] } == a, "undo with a stale selected place: the name a stays selected")
    // The decision Undo makes (ViewerModel.undone uses it): the shown picture a stays shown.
    let r = ViewerList([a, x, b]).afterMoves([(from: b, to: a)], shownIndex: 0)
    check(r.index != nil && r.list.urls[r.index!] == a, "afterMoves: the picture on screen stays a, not the one at the old position")
    check(ViewerList([a, b]).afterMoves([(from: a, to: c)], shownIndex: 1).index == 1, "afterMoves: an untouched shown picture keeps its place")
    // Selection of another place is not moved by an earlier one leaving.
    var list3 = ViewerList([a, b, c])
    list3.select(at: 1)
    list3.remove(a)
    check(list3.selectedIndex.map { list3.urls[$0] } == b, "selected place follows its position when an earlier one leaves")
    list3.remove(b)
    check(list3.selectedIndex == nil, "selected place that left has no index")
    // A move of files that are not in the strip changes no place in it (the viewer then does nothing).
    let other = ViewerList([a, b, c])
    var moved = other.afterMoves([(from: u("p.jpg", in: "/other"), to: u("p.jpg", in: "/elsewhere"))], shownIndex: 1).list
    check(moved.urls == other.urls, "afterMoves: a move that does not touch the strip leaves the places as they are")
    moved.select(at: 2)
    check(moved.urls == other.urls, "afterMoves: a different selection is not a different place")
}

// BAM-153: what the window of the files does (trash b, rename a to b) reaches the strip as moves.
do {
    let list = ViewerList([a, b, c])
    for batches in [[[(from: b, to: u("b.jpg", in: trash)), (from: a, to: b)]],
                    [[(from: b, to: u("b.jpg", in: trash))], [(from: a, to: b)]]] {
        var next = list
        var shown: Int? = 1
        for batch in batches { let r = next.afterMoves(batch, shownIndex: shown ?? 0); next = r.list; shown = r.index }
        check(names(next) == ["b.jpg", "c.jpg"], "forward trash of b and rename of a to b: the strip holds the new b once (\(batches.count) batches)")
        check(shown == nil || next.urls[shown!] == b, "forward trash of b and rename of a to b: the old b is not shown as the new one (\(batches.count) batches)")
    }
    // The viewer's own rename announced a second time changes nothing.
    var own = ViewerList([a, b, c])
    own.select(at: 0)
    own.rename(a, to: u("x.jpg"))
    let again = own.afterMoves([(from: a, to: u("x.jpg"))], shownIndex: 0)
    check(again.list.urls == own.urls && again.index == 0, "an announced rename the strip already has is a no-op")
}

// BAM-153: Undo goes on when a move touches a name of the strip, even if no name changed.
do {
    let z = u("z.jpg")
    // Strip [a]; a.jpg was replaced from outside, renamed to z, now Undo (z -> a): the names are the same.
    let r1 = ViewerList([a]).afterUndo([(from: z, to: a)], shownIndex: 0)
    check(r1.list.urls == [a] && r1.proceed, "undo touching a name of the strip goes on though no name changed")
    // Undo of Replace: the new file goes to the Trash, the old one comes back under the name.
    let r2 = ViewerList([a, b]).afterUndo([(from: a, to: u("a.jpg", in: trash)), (from: u("a.jpg", in: "/old"), to: a)], shownIndex: 0)
    check(r2.list.urls == [a, b] && r2.index == 0 && r2.proceed, "undo of a replace: the place stays and the picture is read again")
    let r3 = ViewerList([a, b]).afterUndo([(from: u("p.jpg", in: "/o"), to: u("q.jpg", in: "/o"))], shownIndex: 0)
    check(!r3.proceed, "a move of other files ends at once")
    let r4 = ViewerList([a, b]).afterUndo([(from: a, to: z)], shownIndex: 0)
    check(r4.proceed, "a changed strip goes on")
    // The viewer's own rename: announced once, dropped once; a later undo of it is not own.
    var own = OwnMoves()
    own.expect(from: a, to: z)
    check(own.consume([(from: a, to: z)]).isEmpty, "own rename: its announcement is dropped")
    check(own.consume([(from: a, to: z)]).count == 1, "own rename: used up by one announcement")
    own.expect(from: a, to: z)
    let rest = own.consume([(from: z, to: a), (from: a, to: z)])
    check(rest.count == 1 && rest[0].from == z, "own rename: only the matching move is dropped, the undo is not")
    // With the own rename dropped nothing remains: no second load.
    var strip = ViewerList([a, b])
    strip.select(at: 0)
    strip.rename(a, to: z)
    var own2 = OwnMoves()
    own2.expect(from: a, to: z)
    check(own2.consume([(from: a, to: z)]).isEmpty && strip.urls == [z, b], "own rename: strip changed once, nothing to do on the announcement")
}

// BAM-154: a copy with Replace in the window of the files. The old file goes to the Trash and the
// new one takes its name, in one message: the picture stays, also when it is the only one.
do {
    var list = ViewerList([a, b, c])
    list.select(at: 1)
    let r = list.afterUndo([(from: b, to: u("b.jpg", in: trash)), (from: b, to: b)], shownIndex: 1)
    check(names(r.list) == ["a.jpg", "b.jpg", "c.jpg"] && r.index == 1 && r.proceed, "replaced picture stays in the strip and is read again")
    var one = ViewerList([b])
    one.select(at: 0)
    let s = one.afterUndo([(from: b, to: u("b.jpg", in: trash)), (from: b, to: b)], shownIndex: 0)
    check(names(s.list) == ["b.jpg"] && s.index == 0, "the only picture is not lost, so the window stays")
    // Without the arrival the picture leaves, as for a plain trash.
    let t = one.afterUndo([(from: b, to: u("b.jpg", in: trash))], shownIndex: 0)
    check(t.list.urls.isEmpty, "a plain trash still takes it out")
    // An arrival under a name of another picture changes nothing in the places.
    var other = ViewerList([a, c])
    other.apply([(from: b, to: b)])
    check(names(other) == ["a.jpg", "c.jpg"], "a new file that was never in the strip is not added")
}

// #38: a batch of thousands of renames, looked at once for each picture and not once for each pair.
do {
    let n = 20_000
    let before = (0..<n).map { u("p\($0).jpg") }
    var list = ViewerList(before)
    let start = Date()
    list.apply((0..<n).map { (from: u("p\($0).jpg"), to: u("q\($0).jpg")) })
    list.apply((0..<n).reversed().map { (from: u("q\($0).jpg"), to: u("p\($0).jpg")) })
    check(list.urls == before, "20,000 renames and back: the same strip")
    check(Date().timeIntervalSince(start) < 5, "20,000 renames take seconds, not minutes")
}

print(failures == 0 ? "all passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
