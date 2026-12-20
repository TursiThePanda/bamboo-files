import Foundation

/// What to do when the destination already has an item with the same name.
enum ConflictChoice { case replace, keepBoth, skip, cancel, merge }

/// What "Apply to all" remembers in one copy or move. Two folders (a merge), two files, and a
/// folder against a file are three different questions: an answer to one is not an answer to
/// another. "Replace all" said about files must never delete a folder, and a Replace said about
/// a folder against a file must not become the answer for every file after it.
struct ConflictMemory {
    private var files: ConflictChoice?
    private var folders: ConflictChoice?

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
    func answer(merge: Bool, mixed: Bool) -> ConflictChoice? {
        if mixed { return nil }
        return merge ? folders : files
    }

    mutating func remember(_ choice: ConflictChoice, merge: Bool, mixed: Bool) {
        if mixed { return }
        if merge { folders = choice } else { files = choice }
    }
}
