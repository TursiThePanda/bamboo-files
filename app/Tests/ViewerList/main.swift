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

print(failures == 0 ? "all passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
