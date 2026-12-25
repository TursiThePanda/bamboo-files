import AppKit

/// Edit > Undo and Redo for file operations on this Mac, as in Finder: Move to Trash, Rename,
/// Move, Copy, Duplicate, New Folder and New Text File.
///
/// Every one of them is described as items that went from one place to another, or as items
/// that were created. Undoing a move moves the items back; undoing a creation moves the new items
/// to the Trash (which Redo takes them out of again). Server operations are not undoable: a server
/// has no Trash to take a deleted file back from.
///
/// The undo steps go to the undo manager of the browser window in front, which is what Edit > Undo
/// uses there. A copy or move that ends later registers with the window it was started in, even
/// when another app or another window is in front by then.
@MainActor
enum FileUndo {
    struct Step: Sendable {
        let from: URL; let to: URL
        /// A move to another disk that could not remove all of the original: `to` is whole and `from`
        /// still holds a part. Undo puts that part in the Trash to make room for the whole.
        var partOfItStays = false
    }

    private final class Target {}
    private static let target = Target()

    /// The front browser window's undo manager. Settings, Get Info and Help keep their own.
    static var current: UndoManager? {
        // A space map in front takes its own steps: Edit > Undo there asks that window's manager,
        // so a step on the browser's would leave the menu grey.
        if let key = NSApp.keyWindow, mapWindows.contains(key) { return key.undoManager }
        if let browser = NSApp.orderedWindows.first(where: NavigationGestures.isBrowser) { return browser.undoManager }
        // The image viewer asks this for its own undo manager, so it must not be asked back:
        // with the viewer as the only window that went round in circles until the stack ran out.
        let other = [NSApp.keyWindow, NSApp.mainWindow].compactMap { $0 }.first { !($0 is ViewerWindow) }
        return other?.undoManager ?? spare
    }

    /// The space map windows (each one tells which it is, see `SpaceMapWindowTag`).
    static let mapWindows = NSHashTable<NSWindow>.weakObjects()

    /// For file changes made while no browser window is open (the image viewer on its own).
    private static let spare = UndoManager()

    /// Counts the steps registered by an operation (not the redo an undo leaves), so a caller can
    /// tell whether the step it registered is still the newest one.
    /// Edit > Undo and Redo count too, so a step is the newest one only when nothing at all
    /// happened to any undo list since.
    static var serial: Int { _ = watching; return count }
    private static var count = 0

    /// The undo manager that took the newest step registered here: not necessarily the front window's.
    private(set) static weak var lastManager: UndoManager?

    private static let watching: [NSObjectProtocol] = [NSNotification.Name.NSUndoManagerDidUndoChange,
                                                       NSNotification.Name.NSUndoManagerDidRedoChange].map {
        NotificationCenter.default.addObserver(forName: $0, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { count += 1 }
        }
    }

    private static func record(_ manager: UndoManager) {
        _ = watching
        count += 1
        lastManager = manager
    }

    /// Items moved (or renamed, or trashed) from `from` to `to`. Undo puts them back.
    /// `emptied`: source folders a merging move removed; Undo makes them again, empty ones too.
    /// `arrived`: files that are under their old name again at once, after the move (a copy that
    /// replaced a file took its name). The image viewer is told in the same message, so its strip
    /// keeps the picture, and its window does not close for the one picture it showed (BAM-154).
    static func moved(_ steps: [Step], emptied: [FolderMerge.EmptiedFolder] = [], arrived: [URL] = [], action: String, in given: UndoManager? = nil) {
        let steps = steps.filter { $0.from.isFileURL && $0.to.isFileURL }
        // The image viewer's strip is told of what the window of the files did, as of an undo (BAM-153).
        announce(steps + arrived.filter(\.isFileURL).map { Step(from: $0, to: $0) })
        guard !steps.isEmpty || !emptied.isEmpty, let manager = given ?? current else { return }
        record(manager)
        moved(later: Task { Batch(steps: steps, folders: emptied) }, on: disks(steps.flatMap { [$0.from, $0.to] } + emptied.map(\.url)),
              restoring: true, action: action, in: manager)
    }

    /// Tells the windows that show these files (the image viewer's strip) what an undo or redo moved.
    private static func announce(_ steps: [Step]) {
        guard !steps.isEmpty else { return }
        NotificationCenter.default.post(name: .filesMovedByUndo, object: steps)
    }

    /// The newest undo or redo that was started. Every one waits for the one before it: the steps of
    /// one undo group, and quick presses of ⌘Z and ⇧⌘Z, do their work in the order they were asked
    /// for. Before this, trashing ran at once while moving back ran in the background, and the two
    /// met on the same names (#48).
    ///
    /// One line for each disk: a share that does not answer holds up only what touches it (#81).
    private static var newest: [String: Task<Void, Never>] = [:]

    private static func inOrder<T: Sendable>(on disks: Set<String>, _ work: @escaping @MainActor () async -> T) -> Task<T, Never> {
        let before = disks.compactMap { newest[$0] }
        let task = Task { @MainActor () -> T in
            for one in before { await one.value }
            return await work()
        }
        let ended = Task { _ = await task.value }
        for disk in disks { newest[disk] = ended }
        return task
    }

    /// Work of an undo or redo that is registered elsewhere (turning a picture back): it takes its
    /// place in the same line, so it finds the files where the steps before it put them.
    static func afterEarlierSteps<T: Sendable>(on urls: [URL], _ work: @escaping @MainActor () async -> T) -> Task<T, Never> {
        inOrder(on: disks(urls), work)
    }

    /// The mount points the items are on, from the mount table: a disk that sleeps is not asked.
    private static func disks(_ urls: [URL]) -> Set<String> {
        let mounts = MountTable.entries().keys.filter { $0 != "/" }
        return Set(Set(urls.map { $0.deletingLastPathComponent().path }).map { folder in
            mounts.filter { folder == $0 || folder.hasPrefix($0 + "/") }.max { $0.count < $1.count } ?? "/"
        })
    }

    /// What one undo or redo works on: the items to move, and the folders that come back with them.
    private struct Batch: Sendable {
        var steps: [Step]
        var folders: [FolderMerge.EmptiedFolder]
    }

    /// `moved` for steps that are known only when an earlier undo or redo has finished: moving
    /// back runs off the main thread (across volumes or on a share it is a copy that takes a
    /// while), so the step that undoes it is registered at once and waits for that result.
    /// `restoring`: this one is an undo, which makes the emptied folders again; a redo removes them.
    private static func moved(later batch: Task<Batch, Never>, on disks: Set<String>, restoring: Bool, action: String, in manager: UndoManager) {
        manager.registerUndo(withTarget: target) { _ in
            MainActor.assumeIsolated {
                let back = inOrder(on: disks) { () -> Batch in
                    let batch = await batch.value
                    let done = (try? await offMain { () -> [Step] in
                        // Undo: the folders first (private), then the files, then the folders' properties.
                        let made = restoring ? FolderMerge.EmptiedFolder.prepare(batch.folders) : []
                        let done = batch.steps.compactMap { step -> Step? in
                            move(step.to, to: step.from, inPlaceOfPart: step.partOfItStays) ? Step(from: step.to, to: step.from) : nil
                        }
                        if restoring { FolderMerge.EmptiedFolder.finish(made) } else { FolderMerge.EmptiedFolder.remove(batch.folders) }
                        return done
                    }) ?? []
                    if done.count < batch.steps.count {
                        Alerts.error(String(localized: "Some items could not be put back"),
                                     detail: String(localized: "They were moved, renamed or deleted since, or something else has their name now."))
                    }
                    announce(done)
                    return Batch(steps: done, folders: batch.folders)
                }
                // Registered while undoing, this becomes the redo (and the other way round).
                moved(later: back, on: disks, restoring: !restoring, action: action, in: manager)
            }
        }
        manager.setActionName(action)
    }

    /// What an item looked like when it was made: which file it is and, for a folder, what was
    /// in it. Undo trashes only an item that still fits its mark.
    struct Mark: Sendable {
        let identity: FileIdentity?
        let children: Set<String>?
    }

    nonisolated static func mark(_ url: URL) -> Mark {
        // A phone's file system makes its file numbers up, so they prove nothing there.
        let identity = Phones.contains(url) ? nil : FileIdentity(url)
        let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        let children = isFolder ? (try? FileManager.default.contentsOfDirectory(atPath: url.path)).map(Set.init) : nil
        return Mark(identity: identity, children: children)
    }

    /// The item at `url` is still the one the mark was taken of, and nothing new was put into it.
    private nonisolated static func fits(_ url: URL, _ mark: Mark) -> Bool {
        if let identity = mark.identity, FileIdentity(url) != identity { return false }
        guard let had = mark.children else { return true }
        let has = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        return has.allSatisfy { had.contains($0) || $0 == ".DS_Store" }
    }

    /// Items that an operation made. Undo moves them to the Trash, unless something else has the
    /// name by then or a folder got new items since (each window has its own undo list, and other
    /// apps change folders too): those stay, and an alert says so.
    /// `marks` are taken here when not given; a job with many items takes them on its own thread.
    static func created(_ urls: [URL], action: String, in given: UndoManager? = nil, marks taken: [URL: Mark]? = nil) {
        let urls = urls.filter(\.isFileURL)
        guard !urls.isEmpty, let manager = given ?? current else { return }
        record(manager)
        var marks = taken ?? [:]
        for url in urls where marks[url] == nil { marks[url] = mark(url) }
        let made = Made(urls: urls, marks: marks)
        created(later: Task { made }, on: disks(made.urls), action: action, in: manager)
    }

    /// New items and what each looked like when it was made.
    private struct Made: Sendable {
        var urls: [URL]
        var marks: [URL: Mark]
    }

    /// `created` for items that are known only when an earlier redo has finished (see `moved(later:)`).
    private static func created(later made: Task<Made, Never>, on disks: Set<String>, action: String, in manager: UndoManager) {
        manager.registerUndo(withTarget: target) { _ in
            MainActor.assumeIsolated {
                let gone = inOrder(on: disks) { () -> [Step] in
                    let made = await made.value
                    let (trashed, kept, noTrash, failed) = (try? await offMain { () -> ([Step], Bool, [URL], [(url: URL, error: Error)]) in
                        var trashed: [Step] = []
                        var kept = false
                        var noTrash: [URL] = [], failed: [(url: URL, error: Error)] = []
                        for url in made.urls {
                            if let mark = made.marks[url], !fits(url, mark) {
                                // Gone or renamed is nothing to tell; something else under the name is.
                                if exists(url) { kept = true }
                                continue
                            }
                            var result: NSURL?
                            do {
                                try FileManager.default.trashItem(at: url, resultingItemURL: &result)
                                if let result {
                                    trashed.append(Step(from: url, to: result as URL))
                                    PutBack.shared.remember([(from: url, trashed: result as URL)])
                                }
                            } catch let error as CocoaError where error.code == .featureUnsupported {
                                noTrash.append(url)
                            } catch let error as CocoaError where [.fileNoSuchFile, .fileReadNoSuchFile].contains(error.code) {
                                // Gone already: what Undo wanted.
                            } catch {
                                failed.append((url, error))
                            }
                        }
                        return (trashed, kept, noTrash, failed)
                    }) ?? ([], false, [], [])
                    TrashStore.shared.refresh()
                    if kept {
                        Alerts.error(String(localized: "Some items were left where they are"),
                                     detail: String(localized: "Something else has their name now, or new items were put into them since."))
                    }
                    // Said, not dropped: the items are still there although Undo was chosen (#49).
                    FileQueue.reportNotTrashed(failed)
                    if !noTrash.isEmpty {
                        let marks = made.marks
                        await FileQueue.offerDelete(noTrash, stillSame: { url in marks[url].map { fits(url, $0) } ?? true })
                    }
                    announce(trashed)
                    return trashed
                }
                uncreated(later: gone, on: disks, action: action, in: manager)
            }
        }
        manager.setActionName(action)
    }

    /// The redo of `created`: takes the items out of the Trash again. They are then created items
    /// once more, so the next undo checks them like the first one did.
    private static func uncreated(later gone: Task<[Step], Never>, on disks: Set<String>, action: String, in manager: UndoManager) {
        manager.registerUndo(withTarget: target) { _ in
            MainActor.assumeIsolated {
                let back = inOrder(on: disks) { () -> Made in
                    let steps = await gone.value
                    let made = (try? await offMain { () -> Made in
                        let urls = steps.filter { move($0.to, to: $0.from) }.map(\.from)
                        return Made(urls: urls, marks: Dictionary(urls.map { ($0, mark($0)) }, uniquingKeysWith: { a, _ in a }))
                    }) ?? Made(urls: [], marks: [:])
                    if made.urls.count < steps.count {
                        Alerts.error(String(localized: "Some items could not be put back"),
                                     detail: String(localized: "They were moved, renamed or deleted since, or something else has their name now."))
                    }
                    announce(steps.filter { made.urls.contains($0.from) }.map { Step(from: $0.to, to: $0.from) })
                    return made
                }
                created(later: back, on: disks, action: action, in: manager)
            }
        }
        manager.setActionName(action)
    }

    /// A change made in place (permissions, a flag). `back` undoes it and `forth` does it again;
    /// each returns whether it worked.
    static func changed(_ url: URL, action: String, in given: UndoManager? = nil,
                        back: @escaping @MainActor () -> Bool, forth: @escaping @MainActor () -> Bool) {
        guard let manager = given ?? current else { return }
        record(manager)
        changed(later: Task { true }, on: disks([url]), action: action, in: manager, back: back, forth: forth)
    }

    /// `worked`: whether the change this one takes back was made at all (see `moved(later:)`).
    private static func changed(later worked: Task<Bool, Never>, on disks: Set<String>, action: String, in manager: UndoManager,
                                back: @escaping @MainActor () -> Bool, forth: @escaping @MainActor () -> Bool) {
        manager.registerUndo(withTarget: target) { _ in
            MainActor.assumeIsolated {
                let done = inOrder(on: disks) { () -> Bool in
                    guard await worked.value else { return false }
                    if back() { return true }
                    Alerts.error(String(localized: "The change could not be undone"),
                                 detail: String(localized: "The item was moved or deleted since, or you may not change it."))
                    return false
                }
                changed(later: done, on: disks, action: action, in: manager, back: forth, forth: back)
            }
        }
        manager.setActionName(action)
    }

    /// A batch rename. Undo and Redo run through `moveAll`, so swapped names go back as well.
    static func renamed(_ steps: [Step], action: String, in given: UndoManager? = nil) {
        announce(steps.filter { $0.from.isFileURL && $0.to.isFileURL })
        guard !steps.isEmpty, let manager = given ?? current else { return }
        record(manager)
        renamed(later: Task { steps }, on: disks(steps.flatMap { [$0.from, $0.to] }), action: action, in: manager)
    }

    /// As `moved(later:)`: a long batch on a share is put back off the main thread.
    private static func renamed(later steps: Task<[Step], Never>, on disks: Set<String>, action: String, in manager: UndoManager) {
        manager.registerUndo(withTarget: target) { _ in
            MainActor.assumeIsolated {
                let back = inOrder(on: disks) { () -> [Step] in
                    let steps = await steps.value
                    let result = (try? await offMain { moveAll(steps.map { Step(from: $0.to, to: $0.from) }) }) ?? MoveResult()
                    let back = result.done + result.elsewhere
                    if !result.elsewhere.isEmpty { reportElsewhere(result.elsewhere) }
                    if back.count < steps.count {
                        Alerts.error(String(localized: "Some items could not be put back"),
                                     detail: String(localized: "They were moved, renamed or deleted since, or something else has their name now."))
                    }
                    announce(back)
                    return back
                }
                renamed(later: back, on: disks, action: action, in: manager)
            }
        }
        manager.setActionName(action)
    }

    struct MoveResult: Sendable {
        /// Steps done as asked.
        var done: [Step] = []
        /// Items that could take neither their new name nor their old one (something took the old
        /// name meanwhile) and got a free name beside it instead.
        var elsewhere: [Step] = []
    }

    /// Renames a batch in which items may take each other's names (a→b, b→a). Only an item whose
    /// new name another item of the batch still has steps aside to a temporary name first; every
    /// other item is renamed in one go, so a crash, a kill or a share that drops in the middle
    /// leaves as few items as possible under a hidden name. An item whose target is taken by
    /// something outside the batch keeps its old name, or gets a free visible name when that is
    /// gone too: it must never stay under the hidden temporary name.
    /// Runs on any thread: a long batch on a share is done off the main one.
    nonisolated static func moveAll(_ steps: [Step]) -> MoveResult {
        let fm = FileManager.default
        // The path as it is written: standardizing gives another text for a name that is gone
        // than for one that is there, and names go while this runs.
        func key(_ url: URL) -> String { url.path.lowercased() }
        var holders: [String: Int] = [:]
        for step in steps { holders[key(step.from), default: 0] += 1 }
        var parked: [(step: Step, temp: URL)] = []
        var direct: [Step] = []
        for step in steps {
            // Its own old name does not count: a change of case only is one item, not two.
            let others = holders[key(step.to), default: 0] - (key(step.to) == key(step.from) ? 1 : 0)
            guard others > 0 else { direct.append(step); continue }
            let temp = step.from.deletingLastPathComponent().appendingPathComponent(".bamboo-rename-\(UUID().uuidString)")
            if (try? fm.moveItem(at: step.from, to: temp)) != nil { parked.append((step, temp)) }
        }
        var result = MoveResult()
        for step in direct {
            // moveItem never writes over anything. A new name that differs only in case "exists"
            // on most disks, as the item itself.
            if !exists(step.to) || FileIdentity.same(step.from, step.to), (try? fm.moveItem(at: step.from, to: step.to)) != nil {
                result.done.append(step)
            }
        }
        for (step, temp) in parked {
            if !exists(step.to), (try? fm.moveItem(at: temp, to: step.to)) != nil {
                result.done.append(step)
            } else if !exists(step.from), (try? fm.moveItem(at: temp, to: step.from)) != nil {
                continue
            } else {
                // "name 2" ... "name 999", then a name no one else can have taken.
                let tries = (2...999).map { numbered(step.from, $0) }
                    + [numbered(step.from, String(UUID().uuidString.prefix(8)))]
                let free = tries.first { !exists($0) && (try? fm.moveItem(at: temp, to: $0)) != nil }
                // If even that failed, the item is still under the hidden name: say where it is
                // rather than leave it there without a word.
                result.elsewhere.append(Step(from: step.from, to: free ?? temp))
            }
        }
        return result
    }

    /// Tells which items ended up under another name than asked.
    static func reportElsewhere(_ steps: [Step]) {
        let names = steps.map { "\($0.from.lastPathComponent) → \($0.to.lastPathComponent)" }.joined(separator: "\n")
        Alerts.error(String(localized: "Some items got another name"),
                     detail: String(localized: "Their names were taken meanwhile, so they were given these names:") + "\n" + names)
    }

    /// "name 2.ext" beside `url`.
    nonisolated static func numbered(_ url: URL, _ n: some CustomStringConvertible) -> URL {
        let ext = url.pathExtension
        let base = url.deletingPathExtension().lastPathComponent
        return url.deletingLastPathComponent().appendingPathComponent("\(base) \(n)" + (ext.isEmpty ? "" : ".\(ext)"))
    }

    /// Something has this name, a link that points nowhere included (fileExists follows links).
    nonisolated static func exists(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }

    /// A file replaced by another one: the old file went to the Trash (`trashed`) and the new one
    /// took its name. Undo trashes the new file and puts the old one back; Redo the other way.
    static func replaced(_ url: URL, trashed: URL, action: String, in given: UndoManager? = nil) {
        guard let manager = given ?? current else { return }
        record(manager)
        replaced(url, later: Task { trashed }, on: disks([url, trashed]), action: action, in: manager)
    }

    /// `trashed` is known only when an earlier undo or redo has finished (see `moved(later:)`); nil
    /// when that one failed, and then there is nothing to swap back.
    private static func replaced(_ url: URL, later trashed: Task<URL?, Never>, on disks: Set<String>, action: String, in manager: UndoManager) {
        manager.registerUndo(withTarget: target) { _ in
            MainActor.assumeIsolated {
                let swapped = inOrder(on: disks) { () -> URL? in
                    guard let trashed = await trashed.value else { return nil }
                    let (newer, back) = (try? await offMain { () -> (URL?, Bool) in
                        var result: NSURL?
                        guard exists(trashed), (try? FileManager.default.trashItem(at: url, resultingItemURL: &result)) != nil,
                              let newer = result as URL? else { return (nil, false) }
                        if move(trashed, to: url) {
                            PutBack.shared.remember([(from: url, trashed: newer)])
                            return (newer, true)
                        }
                        // Leave the newer file in place rather than an empty name.
                        _ = move(newer, to: url)
                        return (newer, false)
                    }) ?? (nil, false)
                    if let newer {
                        // The new file went to the Trash and the old one is back under its name (BAM-153).
                        announce([Step(from: url, to: newer), Step(from: back ? trashed : newer, to: url)])
                    }
                    guard back else {
                        Alerts.error(String(localized: "Some items could not be put back"),
                                     detail: String(localized: "They were moved, renamed or deleted since, or something else has their name now."))
                        return nil
                    }
                    return newer
                }
                replaced(url, later: swapped, on: disks, action: action, in: manager)
            }
        }
        manager.setActionName(action)
    }

    private nonisolated static func unlock(_ item: URL) {
        let inside = FileManager.default.enumerator(at: item, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
        for url in [item] + inside {
            var info = stat()
            if lstat(url.path, &info) == 0, info.st_flags & UInt32(UF_IMMUTABLE) != 0 { lchflags(url.path, info.st_flags & ~UInt32(UF_IMMUTABLE)) }
        }
    }

    private nonisolated static func move(_ source: URL, to target: URL, inPlaceOfPart: Bool = false) -> Bool {
        let fm = FileManager.default
        // Not fileExists, which follows links: a link that points nowhere is an item too.
        guard exists(source) else { return false }
        if inPlaceOfPart, exists(target) {
            var trashed: NSURL?
            guard (try? fm.trashItem(at: target, resultingItemURL: &trashed)) != nil else { return false }
            // Copied and not moved: what kept the original from going (a locked file) was copied along with
            // it, and a move fails as a whole when it cannot remove its source.
            do { try fm.copyItem(at: source, to: target) } catch {
                try? fm.removeItem(at: target)
                if let trashed = trashed as URL?, !exists(target) { try? fm.moveItem(at: trashed, to: target) }
                return false
            }
            // Bamboo's own copy, whole at home again.
            if (try? fm.removeItem(at: source)) == nil { unlock(source); try? fm.removeItem(at: source) }
            return true
        }
        guard !exists(target) else { return false }
        do {
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: source, to: target)
            return true
        } catch {
            return false
        }
    }
}
