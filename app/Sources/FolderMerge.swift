import Foundation

/// Merging a folder into a folder of the same name on a local disk (the walk only: how an item is
/// copied, moved or swapped in is up to the hooks, so this runs, and is tested, without a job).
///
/// What the destination has and the source does not stays. A name that is only in the source is
/// transferred. Folder against folder goes one level down. Anything else is a conflict and the
/// caller decides. For a move the hooks remove each source item as it has arrived, and this
/// removes a source folder only when nothing is left in it: whatever was skipped, cancelled or
/// failed stays where it was.
enum FolderMerge {
    enum Decision { case replace, keepBoth, skip, cancel }

    struct Hooks {
        var isCancelled: () -> Bool
        /// The item is a folder that may be merged: a folder, and not a package (.app, .pages, ...), which is one thing.
        var isMergeable: (URL) -> Bool
        /// A name exists on both sides and they are not two folders.
        var decide: (_ src: URL, _ dst: URL) -> Decision
        /// `dst` does not exist. Puts `src` there (and, for a move, takes it from `src`); throws on any failure.
        var transfer: (_ src: URL, _ dst: URL) throws -> Void
        /// Puts `src` in place of `dst`, which exists (the old one is kept until the new one is complete).
        var replace: (_ src: URL, _ dst: URL) throws -> Void
        /// A free name beside `url` (for Keep Both).
        var unique: (URL) -> URL
        /// Both names are one and the same item on the disk (a link, a hard link): nothing to merge.
        var same: (_ a: URL, _ b: URL) -> Bool
        /// Something now in the destination that this merge put there (not a folder that was already there).
        var placed: (_ src: URL, _ dst: URL) -> Void
        /// An item of the source was left alone (skipped, or it failed).
        var left: (_ src: URL) -> Void
    }

    struct Result {
        var errors: [String] = []
        var cancelled = false
        /// Everything in the source arrived.
        var complete = true
    }

    static func merge(_ src: URL, into dst: URL, move: Bool, hooks: Hooks) -> Result {
        var result = Result()
        result.complete = walk(src, dst, move: move, hooks, &result)
        return result
    }

    /// A real folder (a link to one is not) that is not a package.
    static func isMergeableFolder(_ url: URL) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR else { return false }
        return (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage != true
    }

    private static func exists(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0
    }

    private static func walk(_ src: URL, _ dst: URL, move: Bool, _ hooks: Hooks, _ result: inout Result) -> Bool {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: src.path)) ?? []).sorted()
        var complete = true
        for name in names {
            if hooks.isCancelled() { result.cancelled = true; return false }
            let s = src.appendingPathComponent(name)
            let d = dst.appendingPathComponent(name)

            func transfer(to target: URL, replacing: Bool) {
                do {
                    if replacing { try hooks.replace(s, target) } else { try hooks.transfer(s, target) }
                    hooks.placed(s, target)
                } catch {
                    if hooks.isCancelled() { result.cancelled = true; return }
                    result.errors.append("\(name): \(error.localizedDescription)")
                    hooks.left(s)
                    complete = false
                }
            }

            if !exists(d) {
                transfer(to: d, replacing: false)
            } else if hooks.same(s, d) {
                hooks.left(s)
                complete = false
            } else if hooks.isMergeable(s) && hooks.isMergeable(d) {
                if !walk(s, d, move: move, hooks, &result) { complete = false }
            } else {
                switch hooks.decide(s, d) {
                case .skip: hooks.left(s); complete = false
                case .cancel: result.cancelled = true
                case .keepBoth: transfer(to: hooks.unique(d), replacing: false)
                case .replace: transfer(to: d, replacing: true)
                }
            }
            if result.cancelled { return false }
        }
        // rmdir, not removeItem: it refuses a folder that still has anything in it.
        if move && complete { rmdir(src.path) }
        return complete
    }
}
