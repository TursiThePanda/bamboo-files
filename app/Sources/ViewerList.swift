import Foundation

/// The pictures the image viewer steps through (BAM-152).
///
/// The list is every picture the viewer was opened with, in the order the tab showed them, and it
/// never loses one: a picture that is trashed or moved out only leaves the strip. When Undo
/// brings it back it takes its old place again, with no folder read: the list only learns it
/// from the file moves the undo manager reports.
///
/// A place is told from another by its own number, never by its address: a name can belong to one
/// file now and to another later (delete a.jpg, rename b.jpg to a.jpg), and a name is in the strip
/// at most once.
struct ViewerList: Equatable {
    struct Item: Equatable {
        let id: Int
        var url: URL
        var present: Bool
        /// When it left the strip (a counter): the one that left last is the first to come back.
        var gone = 0
    }

    private(set) var items: [Item]
    private var leaves = 0
    /// The place being looked at (its own number). It survives whatever the list does around it:
    /// when its place goes stale because another place holds its name now, the one that holds the
    /// name is selected (the file the name stands for stays on screen).
    private(set) var selected: Int?

    init(_ urls: [URL]) {
        items = urls.enumerated().map { Item(id: $0.offset, url: $0.element, present: true) }
    }

    /// The pictures now in the list, in order. No address is in it twice.
    var urls: [URL] { items.filter(\.present).map(\.url) }

    /// Selects the place at that position of the strip.
    mutating func select(at index: Int) {
        let ids = presentIDs
        selected = ids.indices.contains(index) ? ids[index] : nil
    }

    /// Where the selected place is in the strip, nil when it has left.
    var selectedIndex: Int? { selected.flatMap { presentIDs.firstIndex(of: $0) } }

    /// What Undo/Redo does to the strip while the picture at `shownIndex` is on screen: the changed list
    /// and the position of the picture to show afterwards (taken after the moves, since the selection can
    /// pass to another place on the way), nil when the shown picture is gone.
    func afterMoves(_ moves: [(from: URL, to: URL)], shownIndex: Int) -> (list: ViewerList, index: Int?) {
        var next = self
        next.select(at: shownIndex)
        next.apply(moves)
        return (next, next.selectedIndex)
    }

    /// `afterMoves` plus the decision whether the viewer goes on: it does when the strip changed, and also
    /// when a move touches a name that is in the strip, even if no name changed: another file may be
    /// under that name now, so the picture is read again. Moves of other files end at once.
    func afterUndo(_ moves: [(from: URL, to: URL)], shownIndex: Int) -> (list: ViewerList, index: Int?, proceed: Bool) {
        let r = afterMoves(moves, shownIndex: shownIndex)
        let names = Set(urls)
        let touches = moves.contains { names.contains($0.from) || names.contains($0.to) }
        return (r.list, r.index, touches || r.list.urls != urls)
    }

    /// A stale place leaves because place `keeper` holds its name.
    private mutating func leaveStale(_ j: Int, keeper: Int) {
        if selected == items[j].id { selected = items[keeper].id }
        leave(j)
    }

    /// The own numbers of the places in the strip, in order.
    var presentIDs: [Int] { items.filter(\.present).map(\.id) }

    private func presentIndex(_ url: URL) -> Int? { items.firstIndex { $0.present && $0.url == url } }

    private mutating func leave(_ i: Int) {
        leaves += 1
        items[i].present = false
        items[i].gone = leaves
    }

    /// The picture is no longer in the folder (trashed, moved away).
    mutating func remove(_ url: URL) {
        if let i = presentIndex(url) { leave(i) }
    }

    /// The picture got another name; it keeps its place.
    mutating func rename(_ old: URL, to new: URL) {
        guard let i = presentIndex(old) else { return }
        items[i].url = new
        for j in items.indices where j != i && items[j].present && items[j].url == new { leaveStale(j, keeper: i) }
    }

    /// What one finished move does to the list.
    mutating func apply(from: URL, to: URL) { apply([(from: from, to: to)]) }

    /// What the moves of one Undo or Redo do to the list. They are done one by one but belong
    /// together, so each is looked up in the list as it was before the first one: with a -> b and
    /// b -> a every picture is found by its own old name. A picture of the list that moved within
    /// its folder was renamed, one that left the folder is gone, and one the list knew before
    /// that comes back (Undo of a trash, a move or a rename that removed it) is in again, at its
    /// old place, unless a picture of the strip has that name.
    mutating func apply(_ moves: [(from: URL, to: URL)]) {
        // Looked up by address: walking the strip for each of thousands of moves froze the app (#38).
        var places: [URL: Int] = [:]
        for i in items.indices where items[i].present && places[items[i].url] == nil { places[items[i].url] = i }
        var renamed: [Int: URL] = [:]   // index -> new address
        var holder: [URL: Int] = [:]    // new address -> index
        var left: Set<Int> = []
        var back: [URL] = []
        var arrived: [URL] = []
        for move in moves {
            // A file that is under that name again at once (a copy that replaced the picture, BAM-154):
            // the picture that left in the same batch comes back below.
            if move.from == move.to { arrived.append(move.to); continue }
            if let i = places[move.from] {
                if renamed[i] != nil || left.contains(i) { continue }
                if Self.sameFolder(move.from, move.to) { renamed[i] = move.to; holder[move.to] = i } else { left.insert(i) }
            } else if let i = holder[move.from], renamed[i] == move.from {
                // A step goes on from where an earlier one of the batch left the picture.
                holder[move.from] = nil
                if Self.sameFolder(move.from, move.to) { renamed[i] = move.to; holder[move.to] = i } else { renamed[i] = nil; left.insert(i) }
            } else {
                back.append(move.to)
            }
        }
        for i in left.sorted() { leave(i) }
        for (i, to) in renamed { items[i].url = to }
        let given = Set(renamed.values)
        var same: [URL: [Int]] = [:]
        for j in items.indices where items[j].present && renamed[j] == nil && given.contains(items[j].url) { same[items[j].url, default: []].append(j) }
        // The file is at that name, so no other place can be: the window of the files may have
        // trashed or renamed one without telling the strip, and its place has gone stale.
        for (i, to) in renamed {
            for j in same[to] ?? [] where items[j].present { leaveStale(j, keeper: i) }
        }
        var shown: Set<URL> = [], away: [URL: Int] = [:]   // away: the one that left last under that address
        for i in items.indices {
            if items[i].present { shown.insert(items[i].url) } else if let j = away[items[i].url], items[j].gone >= items[i].gone { continue } else { away[items[i].url] = i }
        }
        for to in back + arrived where !shown.contains(to) {
            if let i = away[to] { items[i].present = true; shown.insert(to) }
        }
    }

    private static func sameFolder(_ a: URL, _ b: URL) -> Bool {
        // By the text, without asking the disk (see URL.plainPath; this file is also built alone for its test).
        a.deletingLastPathComponent().standardized.path == b.deletingLastPathComponent().standardized.path
    }
}

/// The moves the viewer made itself (rename, move). It has changed the strip already, so when the
/// announcement of the step arrives it is dropped: no second load, no flicker, no lost message.
struct OwnMoves {
    private var pending: [(from: URL, to: URL)] = []

    mutating func expect(from: URL, to: URL) { pending.append((from, to)) }

    /// The moves that are not the viewer's own; each own one is used up by one announcement.
    mutating func consume(_ moves: [(from: URL, to: URL)]) -> [(from: URL, to: URL)] {
        moves.filter { move in
            if let i = pending.firstIndex(where: { $0.from == move.from && $0.to == move.to }) {
                pending.remove(at: i)
                return false
            }
            return true
        }
    }
}

/// Removes its observer when the owner goes away.
final class MoveObservation: @unchecked Sendable {
    private let token: NSObjectProtocol
    init(_ token: NSObjectProtocol) { self.token = token }
    deinit { NotificationCenter.default.removeObserver(token) }
}
