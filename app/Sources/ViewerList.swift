import Foundation

/// The pictures the image viewer steps through (BAM-152).
///
/// `order` is every picture the viewer was opened with, in the order the tab showed them, and it
/// never loses one: a picture that is trashed or moved out only leaves `present`. When Undo
/// brings it back it takes its old place again, with no folder read: the list only learns it
/// from the file moves the undo manager reports.
struct ViewerList {
    private(set) var order: [URL]
    private var present: Set<URL>

    init(_ urls: [URL]) {
        order = urls
        present = Set(urls)
    }

    /// The pictures now in the list, in order.
    var urls: [URL] { order.filter(present.contains) }

    /// The picture is no longer in the folder (trashed, moved away).
    mutating func remove(_ url: URL) { present.remove(url) }

    /// The picture got another name; it keeps its place.
    mutating func rename(_ old: URL, to new: URL) {
        guard let i = order.firstIndex(of: old) else { return }
        order[i] = new
        if present.remove(old) != nil { present.insert(new) }
    }

    /// What a finished move does to the list: a picture of the list that moved within its folder
    /// was renamed, one that left the folder is gone, and one the list knew before that comes
    /// back (Undo of a trash, a move or a rename that removed it) is in again.
    mutating func apply(from: URL, to: URL) {
        if present.contains(from) {
            if Self.sameFolder(from, to) { rename(from, to: to) } else { remove(from) }
        } else if order.contains(to) {
            present.insert(to)
        }
    }

    private static func sameFolder(_ a: URL, _ b: URL) -> Bool {
        a.deletingLastPathComponent().standardizedFileURL.path == b.deletingLastPathComponent().standardizedFileURL.path
    }
}

/// Removes its observer when the owner goes away.
final class MoveObservation: @unchecked Sendable {
    private let token: NSObjectProtocol
    init(_ token: NSObjectProtocol) { self.token = token }
    deinit { NotificationCenter.default.removeObserver(token) }
}
