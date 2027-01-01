import Foundation

/// What to do when the destination already has an item with the same name.
enum ConflictChoice { case replace, keepBoth, skip, cancel, merge }

/// What "Apply to all" remembers in one copy or move. Two folders (a merge), two files, and a
/// folder against a file are three different questions: an answer to one is not an answer to
/// another. "Replace all" said about files must never delete a folder, and a Replace said about
/// a folder against a file must not become the answer for every file after it.
/// Nor does a Replace said where the old item goes to the Trash delete for good where there is none (#242).
struct ConflictMemory {
    /// `noTrash`: the question said that Replace deletes for good.
    private struct Said { let choice: ConflictChoice, noTrash: Bool }
    private var files: Said?
    private var folders: Said?

    /// Whether an earlier answer (or the "For all" rule) may decide here. `told`: it was given to a question that
    /// said that Replace deletes for good.
    static func holds(_ choice: ConflictChoice, noTrash: Bool, told: Bool) -> Bool {
        choice != .replace || !noTrash || told
    }

    /// Whether a pair is "mixed": at least one side is a folder and they are not both mergeable
    /// folders. A package against a package (.app, .rtfd) is a file against a file where the Trash
    /// can take the old one back; without a Trash, Replace deletes the whole bundle for good, so it
    /// is asked every time.
    static func isMixed(merge: Bool, incomingIsFolder: Bool, existingIsFolder: Bool, bothPackages: Bool, noTrash: Bool) -> Bool {
        if merge || !(incomingIsFolder || existingIsFolder) { return false }
        return !(bothPackages && !noTrash)
    }

    /// The remembered answer, if one applies. `merge`: both are folders that may be merged.
    /// `mixed`: at least one side is a folder and they are not both mergeable folders.
    /// `noTrash`: what Replace removes here is gone for good.
    func answer(merge: Bool, mixed: Bool, noTrash: Bool) -> ConflictChoice? {
        if mixed { return nil }
        guard let said = merge ? folders : files, Self.holds(said.choice, noTrash: noTrash, told: said.noTrash) else { return nil }
        return said.choice
    }

    mutating func remember(_ choice: ConflictChoice, merge: Bool, mixed: Bool, noTrash: Bool) {
        if mixed { return }
        let said = Said(choice: choice, noTrash: noTrash)
        if merge { folders = said } else { files = said }
    }
}
