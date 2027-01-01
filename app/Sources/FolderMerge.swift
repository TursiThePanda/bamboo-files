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
        var unique: (URL) throws -> URL
        /// Both names are one and the same item on the disk (a link, a hard link): nothing to merge.
        var same: (_ a: URL, _ b: URL) -> Bool
        /// Something now in the destination that this merge put there (not a folder that was already there).
        var placed: (_ src: URL, _ dst: URL) -> Void
        /// An item of the source was left alone (skipped, or it failed).
        var left: (_ src: URL) -> Void
        /// The names in a folder; throws when it cannot be read (it must not count as empty: the merge
        /// would end as done, without what is in it).
        var list: (_ folder: URL) throws -> [String] = { try FileManager.default.contentsOfDirectory(atPath: $0.path) }
        /// Whether the name is taken (a link that points nowhere has the name too).
        /// Throws when it cannot be found out: the item is then left alone.
        var exists: (_ url: URL) throws -> Bool = { FolderMerge.localExists($0) }
        /// A source folder of a move that is now complete: removes it only if nothing is left in it.
        var removeEmpty: (_ folder: URL) -> Void = { rmdir($0.path) }
        /// A source folder of a move was removed (`removeEmpty` took it), as it was when the walk reached it.
        var emptied: (_ folder: EmptiedFolder) -> Void = { _ in }
    }

    /// A source folder of a move that the merge removed, as it was before: Undo puts it back, empty
    /// ones too (no file moves back into those), with its permissions and dates.
    struct EmptiedFolder: Sendable {
        let url: URL
        let permissions: Int?
        let modified: Date?
        let created: Date?

        /// nil for anything that is not a folder on this Mac.
        init?(_ url: URL) {
            guard url.isFileURL, let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                  attrs[.type] as? FileAttributeType == .typeDirectory else { return nil }
            self.url = url
            permissions = (attrs[.posixPermissions] as? NSNumber)?.intValue
            modified = attrs[.modificationDate] as? Date
            created = attrs[.creationDate] as? Date
        }

        private static func depth(_ folder: EmptiedFolder) -> Int { folder.url.pathComponents.count }

        /// Undo in three steps, as the app does it: `prepare` makes the missing folders (private, 0700, so
        /// nothing in them can be read while the files come back), the files are moved back, then `finish`
        /// gives the folders made here their permissions and dates. Only a folder made here gets them:
        /// whatever already sits at a path (a folder that the user made, a file, a link) is left alone.
        /// A folder that no file came back into (its move failed) gets them too, as an empty folder.
        static func prepare(_ folders: [EmptiedFolder]) -> [EmptiedFolder] {
            let fm = FileManager.default
            var made: [EmptiedFolder] = []
            // Shallowest first: a parent is made before the folder inside it.
            for folder in folders.sorted(by: { depth($0) < depth($1) }) {
                var info = stat()
                if lstat(folder.url.path, &info) == 0 { continue }
                if (try? fm.createDirectory(at: folder.url, withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])) != nil,
                   lstat(folder.url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR { made.append(folder) }
            }
            return made
        }

        /// The last step of Undo, for what `prepare` returned.
        static func finish(_ made: [EmptiedFolder]) {
            let fm = FileManager.default
            // Deepest first: a folder made inside another changes its date, and a parent that is not
            // writable (0555) must not stop the one inside it.
            for folder in made.sorted(by: { depth($0) > depth($1) }) {
                var info = stat()
                guard lstat(folder.url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR else { continue }
                var keep: [FileAttributeKey: Any] = [:]
                if let permissions = folder.permissions { keep[.posixPermissions] = permissions }
                if let created = folder.created { keep[.creationDate] = created }
                if let modified = folder.modified { keep[.modificationDate] = modified }
                try? fm.setAttributes(keep, ofItemAtPath: folder.url.path)
            }
        }

        /// The other way (Redo): each folder goes again if nothing is in it (rmdir refuses otherwise).
        static func remove(_ folders: [EmptiedFolder]) {
            for folder in folders.sorted(by: { depth($0) > depth($1) }) { rmdir(folder.url.path) }
        }
    }

    /// Folders nested deeper than this are a link pointing at its own parent, not real data.
    static let maxDepth = 100

    struct Result {
        var errors: [String] = []
        var cancelled = false
        /// Everything in the source arrived.
        var complete = true
    }

    static func merge(_ src: URL, into dst: URL, move: Bool, hooks: Hooks) -> Result {
        var result = Result()
        result.complete = walk(src, dst, move: move, hooks, &result, depth: 0)
        return result
    }

    /// A real folder (a link to one is not) that is not a package.
    static func isMergeableFolder(_ url: URL) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR else { return false }
        return (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage != true
    }

    static func localExists(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0
    }

    /// Report.txt beside report.txt in the source, one name at the destination. What has it came with this very
    /// merge, so no rule about replacing older items applies to it: the second one stays in the source (#118).
    struct NameClash: LocalizedError {
        var errorDescription: String? {
            String(localized: "Another item from the same folder already has this name at the destination. This one was left where it is.", comment: "After a merge of two folders; the name of the item stands before it")
        }
    }

    private struct UsedNames {
        // Two spellings of one accent are one name here: Swift takes them for equal.
        private var exact: Set<String> = []
        private var folded: Set<String> = []

        private static func fold(_ name: String) -> String {
            name.precomposedStringWithCanonicalMapping.folding(options: .caseInsensitive, locale: nil)
        }

        mutating func insert(_ name: String) {
            exact.insert(name)
            folded.insert(Self.fold(name))
        }

        /// The taken name is one of these. In other letter case it is one only when the destination does not list
        /// the very name: a disk that tells upper and lower case apart has an older item of its own there.
        func clash(with name: String, listed: () -> [String]?) -> Bool {
            if exact.contains(name) { return true }
            guard folded.contains(Self.fold(name)) else { return false }
            return listed()?.contains(name) != true
        }
    }

    private static func walk(_ src: URL, _ dst: URL, move: Bool, _ hooks: Hooks, _ result: inout Result, depth: Int) -> Bool {
        if depth > maxDepth {
            result.errors.append("\(src.lastPathComponent): " + String(localized: "folders nested too deep (a link to itself?)"))
            hooks.left(src)
            return false
        }
        let before = move ? EmptiedFolder(src) : nil
        let names: [String]
        do { names = try hooks.list(src).sorted() } catch {
            if hooks.isCancelled() { result.cancelled = true; return false }
            result.errors.append("\(src.lastPathComponent): \(error.localizedDescription)")
            hooks.left(src)
            return false
        }
        var complete = true
        /// The names in the destination that this merge has put something under, or has merged a folder into.
        var used = UsedNames()
        for name in names {
            if hooks.isCancelled() { result.cancelled = true; return false }
            let s = src.appendingPathComponent(name)
            let d = dst.appendingPathComponent(name)

            func transfer(to place: () throws -> URL, replacing: Bool) {
                do {
                    let target = try place()
                    if replacing { try hooks.replace(s, target) } else { try hooks.transfer(s, target) }
                    hooks.placed(s, target)
                    used.insert(target.lastPathComponent)
                } catch { failed(error) }
            }
            func failed(_ error: Error) {
                if hooks.isCancelled() { result.cancelled = true; return }
                result.errors.append("\(name): \(error.localizedDescription)")
                hooks.left(s)
                complete = false
            }

            let taken: Bool
            do { taken = try hooks.exists(d) } catch {
                failed(error)
                if result.cancelled { return false }
                continue
            }
            if !taken {
                transfer(to: { d }, replacing: false)
            } else if hooks.same(s, d) {
                hooks.left(s)
                complete = false
            } else if used.clash(with: name, listed: { try? hooks.list(dst) }) {
                failed(NameClash())
            } else if hooks.isMergeable(s) && hooks.isMergeable(d) {
                used.insert(name)
                if !walk(s, d, move: move, hooks, &result, depth: depth + 1) { complete = false }
            } else {
                switch hooks.decide(s, d) {
                case .skip: hooks.left(s); complete = false
                case .cancel: result.cancelled = true
                case .keepBoth: transfer(to: { try hooks.unique(d) }, replacing: false)
                case .replace: transfer(to: { d }, replacing: true)
                }
            }
            if result.cancelled { return false }
        }
        // Only a folder with nothing left in it (rmdir locally): whatever was not listed or not moved stays.
        if move && complete {
            hooks.removeEmpty(src)
            if let before, !localExists(src) { hooks.emptied(before) }
        }
        return complete
    }
}
