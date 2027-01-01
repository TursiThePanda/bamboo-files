import Foundation

/// A move outside the copy queue (the image viewer, Undo and Redo) that may lead to another disk, where it is
/// a copy. The copy gets its name only when it is whole, so a quit, a crash or a disk that is pulled out leaves
/// no cut-off file that looks complete (#119, #123); what it leaves is removed at the next start.
/// Blocks: call it off the main thread, between `RenameWork.begin` and `end`.
enum WholeMove {
    /// The item is whole at its new place, but not all of the original could be removed.
    struct OriginalStays: LocalizedError {
        let reason: String
        var errorDescription: String? {
            String(localized: "Everything was copied, but the original could not be removed completely. \(reason)", comment: "After a move to another disk; %@ is the reason, a sentence of its own")
        }
    }

    /// `toPhone`: a rename there may be a copy of its own, so the item gets its name at once.
    /// `fromPhone`: the dates of its files prove nothing. `acrossDisks` is found out when it is not given.
    static func move(_ source: URL, to target: URL, toPhone: Bool, fromPhone: Bool = false, acrossDisks: Bool? = nil, notes: URL = UnfinishedCopies.notes) throws {
        guard !toPhone, acrossDisks ?? areOnTwoDisks(source, target) else {
            try FileManager.default.moveItem(at: source, to: target)
            return
        }
        let record = SourceRecord(source, dates: !fromPhone)
        try copy(source, to: target, fromPhone: fromPhone, notes: notes)
        do { try record.takeAway(source, arrivedAt: target) } catch { throw OriginalStays(reason: error.localizedDescription) }
    }

    /// Throws without leaving anything at `target`, also when something else has that name by then.
    static func copy(_ source: URL, to target: URL, fromPhone: Bool = false, notes: URL = UnfinishedCopies.notes) throws {
        let parts = UnfinishedCopies(notes: notes)
        defer { parts.finished() }
        let part = parts.name(beside: target)
        do {
            // Not FileManager's copyItem: on some shares it fails for a hidden name, over an attribute nobody needs.
            try CopyWatch.copy(source, to: part, fromPhone: fromPhone)
            try UnfinishedCopies.rename(part, to: target)
        } catch {
            if !UnfinishedCopies.remove(part) { parts.removeLater() }
            throw error
        }
    }

    private static func areOnTwoDisks(_ source: URL, _ target: URL) -> Bool {
        var from = stat(), to = stat()
        guard lstat(source.path, &from) == 0, stat(target.deletingLastPathComponent().path, &to) == 0 else { return false }
        return from.st_dev != to.st_dev
    }
}
