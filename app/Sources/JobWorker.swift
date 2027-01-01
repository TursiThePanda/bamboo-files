import AppKit
import Combine
import os

/// The part of a job that runs off the main thread.
final class JobWorker: @unchecked Sendable {
    enum Result { case ok, cancelled, failed(String) }

    let job: FileJob
    let kind: FileJob.Kind
    let sources: [URL]
    let destination: URL
    private let format: ArchiveFormat
    private let password: String?
    private let encryptNames: Bool
    private let split: ArchiveSplit
    private let convert: ConvertOptions?
    var finishedBytes: Int64 = 0
    var currentBytes: Int64 = 0
    private var lastUpdate = Date.distantPast
    var startTime = Date()
    private var applyToAll = ConflictMemory()
    /// The "For all" rule chosen in the conflict dialog; it decides what it can before the dialog.
    private var conflictRule: ConflictRule?
    /// The rule was chosen in a question that said that Replace deletes for good.
    private var ruleToldNoTrash = false
    /// The question about the item that is being replaced said that it is deleted for good (#242).
    private var replacesForGood = false

    init(job: FileJob) {
        self.job = job
        self.kind = MainActor.assumeIsolated { job.kind }
        self.sources = MainActor.assumeIsolated { job.sources }
        self.destination = MainActor.assumeIsolated { job.destination }
        self.format = MainActor.assumeIsolated { job.format }
        self.password = MainActor.assumeIsolated { job.password }
        self.encryptNames = MainActor.assumeIsolated { job.encryptNames }
        self.split = MainActor.assumeIsolated { job.split }
        self.convert = MainActor.assumeIsolated { job.convert }
    }

    /// Temporary names on this Mac's disks for what is not complete yet.
    let parts = UnfinishedCopies()
    /// The same on a server.
    let uploads = UnfinishedUploads()
    /// The file on a server that an upload is writing, until it is whole.
    var cutOff: String?

    /// Takes an unfinished copy away. When that does not work it is said, also after Cancel.
    func removePart(_ part: URL) {
        if UnfinishedCopies.remove(part) { return }
        parts.removeLater()
        job.notices.append(String(localized: "The unfinished copy could not be removed: \(part.path)", comment: "%@ is a path"))
    }

    /// After a swap that failed: the new copy goes, unless it is the only one left (`Stranded`).
    func removeUnlessKept(_ part: URL, _ error: Error) {
        guard let stranded = error as? SafeReplace.Stranded else { removePart(part); return }
        if stranded.path == part.path { parts.keep() }
    }

    func run() -> Result {
        defer { parts.finished(); uploads.finished() }
        if kind == .compress { return compress() }
        if kind == .extract { return extract() }
        if kind == .convert { return convertImages() }
        if !destination.isFileURL || sources.contains(where: { !$0.isFileURL }) { return runRemote() }
        let destVolume = destination.volumeURL
        // Moves within one disk are a rename: instant, no bytes to count.
        let needsCopy = sources.contains { kind == .copy || $0.volumeURL != destVolume }
        if needsCopy {
            let total = sources.reduce(Int64(0)) { $0 + Self.size(of: $1) }
            publish { $0.totalBytes = total }
        }
        startTime = Date()
        var errors: [String] = []
        // The destination and every folder above it, as the disk knows them: a folder must not
        // go into itself by a path that only looks different (through a link, in other letter case).
        let above = FileIdentity.chain(destination)

        for src in sources {
            if job.cancelRequested { return .cancelled }
            let name = src.lastPathComponent
            if !job.duplicates, let id = FileIdentity(src), above.contains(id) {
                errors.append("\(name): " + String(localized: "A folder cannot be copied or moved into itself."))
                continue
            }
            var target = job.duplicates ? Self.duplicateName(src) : destination.appendingPathComponent(name)
            var replacing = false
            var merging = false
            if job.duplicates {
                // The name is free already.
            } else if target.standardizedFileURL == src.standardizedFileURL || FileIdentity.same(target, src) {
                // Copy onto itself (same folder, by whatever path): make a copy next to it, like Finder.
                if kind == .move { continue }
                target = FileQueue.uniqueURL(target)
            } else if FileUndo.exists(target) {
                // (Not fileExists: a link that points nowhere has the name too.)
                let choice = resolveConflict(target, incoming: { localSide(src, deep: $0) }, existing: { localSide(target, deep: $0) }, merge: FolderMerge.isMergeableFolder(src) && FolderMerge.isMergeableFolder(target), noTrash: !hasTrash(target))
                switch choice {
                case .skip: continue
                case .cancel: return .cancelled
                case .keepBoth: target = FileQueue.uniqueURL(target)
                case .merge, .replace:
                    // Removing a folder to put something from inside it in its place would remove
                    // the source with it; merging a folder with one that holds it would never end.
                    if let id = FileIdentity(target), FileIdentity.chain(src.deletingLastPathComponent()).contains(id) {
                        errors.append(choice == .merge
                            ? String(localized: "“\(name)” cannot be merged with a folder that contains it.", comment: "%@ is a folder name")
                            : String(localized: "“\(name)” cannot be replaced by an item it contains.", comment: "%@ is a file or folder name"))
                        continue
                    }
                    if choice == .merge { merging = true } else { replacing = true }
                }
            }
            publish { $0.currentName = name }
            if merging {
                if mergeFolder(src, into: target, volume: destVolume, errors: &errors) { return .cancelled }
                continue
            }
            do {
                try place(src, at: target, replacing: replacing, volume: destVolume)
                placed(src, target, errors: &errors)
            } catch is JobCancelled {
                return .cancelled
            } catch {
                errors.append("\(name): \(error.localizedDescription)")
            }
        }
        return errors.isEmpty ? .ok : .failed(errors.joined(separator: "\n"))
    }

    /// "photo copy.jpg" beside "photo.jpg"; a number when that is taken, too.
    private static func duplicateName(_ src: URL) -> URL {
        let isFolder = (try? src.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        let (original, ext) = NumberedName.split(src.lastPathComponent, isFolder: isFolder)
        let base = String(localized: "\(original) copy", comment: "Name of a duplicated file; %@ is the original name without its extension")
        return FileQueue.uniqueURL(src.deletingLastPathComponent().appendingPathComponent(base + (ext.isEmpty ? "" : "." + ext)), isFolder: isFolder)
    }

    private struct JobCancelled: Error {}

    /// A Move with Replace whose two sides are one item, reached by two mounts or two addresses (#103).
    /// Neither the path nor the disk's number tells: every mount has its own. Removing the source would
    /// remove the only copy there is.
    struct SameItem: LocalizedError {
        var errorDescription: String? { String(localized: "It is the same item in both places, reached in two ways, so it was not moved.") }
    }

    /// Whether the folder of `src` is the one in which `landing` has just been written: its name is made up
    /// for this one job, so it can be seen beside `src` only if both folders are one.
    static func isSameFolder(_ src: URL, _ landing: URL) -> Bool {
        FileUndo.exists(src.deletingLastPathComponent().appendingPathComponent(landing.lastPathComponent, isDirectory: false))
    }

    /// A link inside a folder that is merged into one on a server or a phone is left out, as in any other
    /// folder sent there: it would send what it points to, even ~/.ssh, out of a folder that only looks
    /// harmless (#112). Each item of a merge is sent on its own, and one picked on its own is followed.
    static func refuseLink(_ src: URL) throws {
        guard src.isFileURL, isLink(src.path) else { return }
        throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: String(localized: "It is a link, and links inside a folder are left out.")])
    }

    /// Moves whose copy is whole but whose original could not be removed completely, by the target.
    /// The copy counts: it is there for Undo, and the message is about the original (#56).
    /// `undo`: what stays is a part of what was copied, so Undo may put the whole in its place. Not when it was
    /// added or changed meanwhile (#115): that is nowhere else.
    private var originalStays: [URL: (reason: String, undo: Bool)] = [:]

    /// The Undo step of an item that arrived; says so when its original could not be removed.
    private func placed(_ src: URL, _ target: URL, errors: inout [String]) {
        let stays = originalStays.removeValue(forKey: target)
        job.transfers.append(FileUndo.Step(from: src, to: target, partOfItStays: stays?.undo == true))
        if kind == .copy { job.marks[target] = FileUndo.mark(target) }
        if let stays {
            errors.append("\(src.lastPathComponent): " + String(localized: "Everything was copied, but the original could not be removed completely. \(stays.reason)", comment: "After a move to another disk; %@ is the reason, a sentence of its own"))
        }
    }

    /// Puts one item at `target`, copying it or (a move on one disk) renaming it, and for a move
    /// taking it from `src` only once it has arrived whole. Replace: the new item is written under
    /// a temporary name beside the old one, and the old one goes only when the new one is
    /// complete. A failed or cancelled copy loses nothing. Throws `JobCancelled` on cancel.
    private func place(_ src: URL, at target: URL, replacing: Bool, volume destVolume: URL?) throws {
        let fm = FileManager.default
        if kind == .move && src.volumeURL == destVolume {
            // On one disk nothing is copied: the item only changes its name, twice for a Replace. Never one of
            // `parts`: that is the item itself, and what those leave behind is deleted after a crash.
            let landing = replacing ? Self.temporaryName(beside: target) : target
            // Where the item belongs, should the app end while it has the hidden name (#104).
            let parked = replacing ? ParkedItem(landing, belongsAt: src) : nil
            defer { parked?.settled() }
            try fm.moveItem(at: src, to: landing)
            if replacing {
                do { try swapIn(landing, for: target) } catch {
                    guard let stranded = error as? SafeReplace.Stranded else {
                        try? fm.moveItem(at: landing, to: src)
                        throw error
                    }
                    if (try? fm.moveItem(at: URL(fileURLWithPath: stranded.path), to: src)) != nil { throw stranded.underlying }
                    throw stranded
                }
            }
        } else {
            let size = Self.size(of: src)
            // Under its own name only when all of it is there, so that nothing unfinished looks complete,
            // not even after a crash (#59). A rename on a phone may be a copy: there it gets its name at once.
            let direct = !replacing && Phones.contains(target)
            let landing = direct ? target : parts.name(beside: target)
            let original = kind == .move && replacing ? FileIdentity(src) : nil
            // Taken before the first byte is read: what differs from it afterwards was not copied like that (#115).
            let record = kind == .move ? SourceRecord(src, dates: !Phones.contains(src)) : nil
            do {
                // Asked again, right before: copyfile would copy into a folder of that name, and it is not ours to remove.
                if direct, FileUndo.exists(target) { throw UnfinishedCopies.NameTaken(name: target.lastPathComponent) }
                do { try copy(src, to: landing) } catch {
                    let nsError = error as NSError
                    if direct, nsError.domain == NSPOSIXErrorDomain, nsError.code == Int(EEXIST) { throw error }
                    removePart(landing)
                    throw error
                }
                if job.cancelRequested {
                    removePart(landing)
                    throw JobCancelled()
                }
                if !direct {
                    do {
                        // Seen now, before anything is removed: the old item is the source itself, reached another way.
                        if replacing, kind == .move, Self.isSameFolder(src, landing) { throw SameItem() }
                        if replacing { try swapIn(landing, for: target) } else { try UnfinishedCopies.rename(landing, to: target) }
                    } catch {
                        removeUnlessKept(landing, error)
                        throw error
                    }
                }
            }
            finishedBytes = finishedBytes.addingCapped(size)
            currentBytes = 0
            report(force: true)
            // Only now, with everything copied: copy() throws when a single file failed. Links that a
            // phone cannot hold were left out: they stay, with the folders they are in (#3).
            if let record {
                if replacing, FileIdentity(src) != original { throw SameItem() }
                if skippedLinks && !Self.isLink(src.path) {
                    try record.takeAway(src, arrivedAt: target, linksLeftOut: true)
                } else {
                    do { try record.takeAway(src, arrivedAt: target) } catch {
                        let isPart = !(error is SourceRecord.Changed || error is SourceItems.Stayed || error is SourceItems.NotEmptied)
                        originalStays[target] = (error.localizedDescription, isPart)
                    }
                }
            }
        }
    }

    /// Merges the folder `src` into the existing folder `target`. Every item that arrives is
    /// recorded for Undo as it does (a copy: the new item, to be trashed; a move: the step back;
    /// a replaced file is in the Trash, in `job.replaced`), so a cancel in the middle undoes
    /// exactly what happened. An existing folder is not recorded: Undo leaves it. Returns true
    /// when the job was cancelled.
    private func mergeFolder(_ src: URL, into target: URL, volume destVolume: URL?, errors: inout [String]) -> Bool {
        var stays: [String] = []
        let hooks = FolderMerge.Hooks(
            isCancelled: { [job] in job.cancelRequested },
            isMergeable: { FolderMerge.isMergeableFolder($0) },
            decide: { [self] s, d in
                // Folder against file (either way) is asked like any conflict; Merge is not offered.
                switch resolveConflict(d, incoming: { localSide(s, deep: $0) }, existing: { localSide(d, deep: $0) }, noTrash: !hasTrash(d), inMerge: true) {
                case .replace, .merge: return .replace
                case .keepBoth: return .keepBoth
                case .skip: return .skip
                case .cancel: return .cancel
                }
            },
            transfer: { [self] s, d in
                if Phones.contains(d) { try Self.refuseLink(s) }
                try place(s, at: d, replacing: false, volume: destVolume)
            },
            replace: { [self] s, d in
                if Phones.contains(d) { try Self.refuseLink(s) }
                // The item to be replaced must not hold the one that replaces it.
                if let id = FileIdentity(d), FileIdentity.chain(s.deletingLastPathComponent()).contains(id) {
                    throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey:
                        String(localized: "“\(d.lastPathComponent)” cannot be replaced by an item it contains.", comment: "%@ is a file or folder name")])
                }
                try place(s, at: d, replacing: true, volume: destVolume)
            },
            unique: { FileQueue.uniqueURL($0) },
            same: { FileIdentity.same($0, $1) },
            placed: { [self] s, d in placed(s, d, errors: &stays) },
            left: { [self] s in
                // What stays behind will not be transferred: the bar must still be able to reach its end.
                let size = Self.size(of: s, isCancelled: { [job] in job.cancelRequested })
                publish { $0.totalBytes = max(0, $0.totalBytes - size) }
            },
            emptied: { [job] in job.emptied.append($0) })
        let result = FolderMerge.merge(src, into: target, move: kind == .move, hooks: hooks)
        errors += result.errors + stays
        return result.cancelled
    }

    // MARK: Copy with progress (copyfile clones on APFS and keeps all metadata)

    /// Copies `src` to `dst`, which must not exist yet. Throws when anything in it could not be
    /// copied: the caller removes the source of a move only after a copy that did not throw.
    func copy(_ src: URL, to dst: URL) throws {
        let state = copyfile_state_alloc()
        defer { copyfile_state_free(state) }
        let context = Unmanaged.passUnretained(self).toOpaque()
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), context)
        let callback: copyfile_callback_t = { what, stage, state, source, target, ctx in
            guard let ctx else { return stage == COPYFILE_ERR ? COPYFILE_QUIT : COPYFILE_CONTINUE }
            let worker = Unmanaged<JobWorker>.fromOpaque(ctx).takeUnretainedValue()
            return worker.progress(what: what, stage: stage, state: state, source: source, target: target)
        }
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(callback, to: UnsafeRawPointer.self))
        // A phone (MTP) keeps file contents only. Droidmount's file system accepts permissions
        // and extended attributes and drops them, so copies to a phone send the data alone, and
        // copies from it take the data and dates (there is nothing else to read).
        // COPYFILE_CLONE brings "never follow a link" and "never write over a file" with it; the
        // phone copies ask for both by name. Without them a link inside a folder arrived as a
        // copy of whatever it points to, a large folder included.
        let flags: copyfile_flags_t
        var from = src
        copyFailure = nil
        skipLinks = false
        skippedLinks = false
        unlocked = [:]
        if Phones.contains(dst) {
            flags = copyfile_flags_t(COPYFILE_DATA | COPYFILE_RECURSIVE | COPYFILE_NOFOLLOW_SRC | COPYFILE_EXCL)
            // A phone has no links: the ones inside a folder are left out, and a link picked on
            // its own is meant and sends what it points to (the same rule as for servers).
            skipLinks = true
            if Self.isLink(src.path) { from = src.resolvingSymlinksInPath() }
        } else if Phones.contains(src) {
            flags = copyfile_flags_t(COPYFILE_DATA | COPYFILE_STAT | COPYFILE_RECURSIVE | COPYFILE_NOFOLLOW_SRC | COPYFILE_EXCL)
        } else {
            flags = copyfile_flags_t(COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_CLONE)
        }
        let rc = copyfile(from.path, dst.path, state, flags)
        let code = errno
        // The caller sees the cancel and removes what was written.
        if job.cancelRequested { return }
        if let failure = copyFailure {
            // Name the file inside a folder that failed, not only the folder.
            var text = NSError(domain: NSPOSIXErrorDomain, code: Int(failure.code)).localizedDescription
            if let path = failure.path, path != from.path {
                let inside = path.hasPrefix(from.path + "/") ? String(path.dropFirst(from.path.count + 1)) : (path as NSString).lastPathComponent
                text = "\(inside): \(text)"
            }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(failure.code), userInfo: [NSLocalizedDescriptionKey: text])
        }
        if rc != 0 { throw NSError(domain: NSPOSIXErrorDomain, code: Int(code == 0 ? EIO : code)) }
    }

    private var fileStartBytes: Int64 = 0
    /// The first error copyfile reported for the copy that is running, with the file it was on.
    private var copyFailure: (code: Int32, path: String?)?
    /// Leave links inside a folder out (copies to a phone).
    private var skipLinks = false
    /// The copy that ran last left at least one link out.
    private var skippedLinks = false
    /// Copied folders whose lock was taken off, or that were made writable, while their contents arrive, with what they had.
    private var unlocked: [String: (flags: UInt32, mode: mode_t)] = [:]

    private static func isLink(_ path: UnsafePointer<CChar>) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFLNK
    }

    fileprivate func progress(what: Int32, stage: Int32, state: copyfile_state_t?, source: UnsafePointer<CChar>?, target: UnsafePointer<CChar>?) -> Int32 {
        // Read first: after anything else here, or after copyfile returns, errno may belong to another call.
        let code = errno
        // A locked folder: copyfile locks the new folder as soon as it has made it, and then
        // nothing can be put into it. The lock comes off until the folder is full. (copyfile
        // sets it again on the way out of the folder; the line below is for when it does not.)
        // The same for a folder that is read-only.
        if stage == COPYFILE_FINISH, let target {
            if what == COPYFILE_RECURSE_DIR {
                var info = stat()
                let locks = UInt32(UF_IMMUTABLE | UF_APPEND)
                if lstat(target, &info) == 0, info.st_flags & locks != 0 || info.st_mode & S_IRWXU != S_IRWXU {
                    if info.st_flags & locks != 0 { chflags(target, info.st_flags & ~locks) }
                    if info.st_mode & S_IRWXU != S_IRWXU { chmod(target, info.st_mode & 0o7777 | S_IRWXU) }
                    unlocked[String(cString: target)] = (info.st_flags, info.st_mode & 0o7777)
                }
            } else if what == COPYFILE_RECURSE_DIR_CLEANUP, let had = unlocked.removeValue(forKey: String(cString: target)) {
                chmod(target, had.mode)
                chflags(target, had.flags)
            }
        }
        if stage == COPYFILE_ERR {
            // An attribute the target disk cannot hold is dropped, as Finder does: the contents
            // still arrive. (If copyfile counts it as a failure of the file, that comes as an
            // error of its own.)
            if what == COPYFILE_COPY_XATTR { return COPYFILE_CONTINUE }
            // Anything else ends this copy. "Continue" here made copyfile carry on and report
            // success, so a move then deleted source files that had never arrived, and on a full
            // disk it tried the same file again for ever.
            if copyFailure == nil { copyFailure = (code == 0 ? EIO : code, source.map { String(cString: $0) }) }
            return COPYFILE_QUIT
        }
        while job.pauseRequested && !job.cancelRequested { Thread.sleep(forTimeInterval: 0.2) }
        if job.cancelRequested { return COPYFILE_QUIT }
        if skipLinks, what == COPYFILE_RECURSE_FILE, stage == COPYFILE_START, let source, Self.isLink(source) {
            skippedLinks = true
            return COPYFILE_SKIP
        }
        if what == COPYFILE_COPY_DATA && stage == COPYFILE_PROGRESS, let state {
            var copied: off_t = 0
            copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &copied)
            currentBytes = fileStartBytes + Int64(copied)
            report(force: false)
        } else if what == COPYFILE_RECURSE_FILE && stage == COPYFILE_FINISH {
            // A whole file inside a folder is done: move the base forward.
            fileStartBytes = currentBytes
        }
        return COPYFILE_CONTINUE
    }

    func report(force: Bool) {
        let now = Date()
        guard force || now.timeIntervalSince(lastUpdate) > 0.1 else { return }
        lastUpdate = now
        let done = finishedBytes.addingCapped(currentBytes)
        let speed = Double(done) / max(0.001, now.timeIntervalSince(startTime))
        publish {
            $0.doneBytes = done
            $0.bytesPerSecond = speed
        }
        if force { fileStartBytes = 0 }
    }

    // MARK: Conflicts

    /// A local item as the conflict dialog shows it.
    private func localSide(_ url: URL, deep: Bool) -> ConflictSide {
        ConflictSide.local(url, deep: deep, isCancelled: { [job] in job.cancelRequested })
    }

    /// `merge`: both items are folders, which may be merged (local disks only for now). Merge is offered first and
    /// is the default. "Apply to all" is kept apart for folders (a merge) and for files (what is
    /// inside them), so a "Merge all" does not decide the files and a "Replace all" of files does
    /// not replace a folder.
    ///
    /// The "For all" rule (replace only older, skip same) is applied first: it decides file against
    /// file without a dialog, and merges folders so that it reaches the files inside. What it
    /// cannot decide is asked. `incoming` and `existing` give the item as the dialog shows it; with
    /// `false` a folder is not walked for its size.
    func resolveConflict(_ target: URL, incoming: (_ deep: Bool) -> ConflictSide, existing: (_ deep: Bool) -> ConflictSide, merge: Bool = false, noTrash: Bool = false, inMerge: Bool = false) -> ConflictChoice {
        // What an earlier answer decides for good was said for good, and what is asked now says it.
        replacesForGood = noTrash
        if let rule = conflictRule {
            if merge { return .merge }
            let a = incoming(false), b = existing(false)
            if !a.isDirectory, !b.isDirectory, let outcome = rule.outcome(incoming: a, existing: b) {
                let choice = outcome == .replace ? ConflictChoice.replace : .skip
                if ConflictMemory.holds(choice, noTrash: noTrash, told: ruleToldNoTrash) { return choice }
            }
        }
        // A folder on one side only (or on both, where they cannot merge) is never decided by an
        // earlier "Apply to all": Replace would delete the folder. It is asked, and not remembered.
        let a = incoming(false), b = existing(false)
        let packages = a.url.isFileURL && b.url.isFileURL
            && (try? a.url.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true
            && (try? b.url.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true
        let mixed = ConflictMemory.isMixed(merge: merge, incomingIsFolder: a.isDirectory, existingIsFolder: b.isDirectory, bothPackages: packages, noTrash: noTrash)
        if let all = applyToAll.answer(merge: merge, mixed: mixed, noTrash: noTrash) { return all }
        // Gathered here, off the main thread: a folder is walked for its size (capped, and it
        // stops when the job is cancelled).
        let incoming = incoming(true), existing = existing(true)
        if job.cancelRequested { return .cancel }
        var rulePopup: NSPopUpButton?
        var choice = ConflictChoice.cancel
        var all = false
        var picked: ConflictRule?
        var pickedAny = false
        // More items may follow, also inside the one folder that is being merged (#53).
        let several = sources.count > 1 || inMerge
        let incomingTitle = kind == .move ? String(localized: "Moved", comment: "Copy conflict: the item being moved")
            : String(localized: "Copied", comment: "Copy conflict: the item being copied")
        DispatchQueue.main.sync {
            let alert = NSAlert()
            let name = target.lastPathComponent
            let folder = target.deletingLastPathComponent().lastPathComponent
            alert.messageText = String(localized: "“\(name)” already exists in \(folder).", comment: "Copy conflict; first %@ is a file name, second a folder name")
            // Said before the click: a server has no Trash, so Replace there cannot be taken back.
            alert.informativeText = noTrash
                ? (merge
                    ? String(localized: "Merge keeps the items that are only in the existing folder. Replace deletes the whole existing folder, those items too, for good: this place has no Trash, so it cannot be undone.")
                    : String(localized: "Replacing it deletes the existing item for good: this place has no Trash, so it cannot be undone."))
                : merge
                ? String(localized: "Merge keeps the items that are only in the existing folder. Replace puts the whole existing folder in the Trash, those items too, where the disk has one.")
                : String(localized: "Replacing it moves the existing item to the Trash where the disk has one.")
            let compare = ConflictCompareView.accessory(incoming: incoming, existing: existing, incomingTitle: incomingTitle)
            // More conflicts may follow: a rule for all of them.
            if several || incoming.isDirectory {
                let popup = NSPopUpButton(frame: .zero, pullsDown: false)
                popup.addItems(withTitles: [String(localized: "Ask each time", comment: "Copy conflict, For all: no rule"),
                                            String(localized: "Replace only older", comment: "Copy conflict, For all: replace an item only with a newer one, skip the rest"),
                                            String(localized: "Skip same", comment: "Copy conflict, For all: skip items with the same size and date")])
                // The rule in force is shown, and "Ask each time" lifts it.
                popup.selectItem(at: [nil, ConflictRule.replaceOlder, .skipSame].firstIndex(where: { $0 == conflictRule }) ?? 0)
                let label = NSTextField(labelWithString: String(localized: "For all:", comment: "Copy conflict: label of the rule applied to every conflict"))
                let row = NSStackView(views: [label, popup])
                row.spacing = 6
                let stack = NSStackView(views: [compare, row])
                stack.orientation = .vertical
                stack.spacing = 10
                // Left, like the "Apply to all" box NSAlert puts below the accessory; centred, the two lined up differently.
                stack.alignment = .leading
                stack.frame.size = stack.fittingSize
                alert.accessoryView = stack
                rulePopup = popup
            } else {
                alert.accessoryView = compare
            }
            var buttons: [(String, ConflictChoice)] = []
            if merge { buttons.append((String(localized: "Merge", comment: "Copy conflict button: two folders become one"), .merge)) }
            buttons.append((String(localized: "Replace"), .replace))
            buttons.append((String(localized: "Keep Both"), .keepBoth))
            // With one item Skip and Cancel are the same thing.
            if several { buttons.append((String(localized: "Skip"), .skip)) }
            buttons.append((String(localized: "Cancel"), .cancel))
            for button in buttons { alert.addButton(withTitle: button.0) }
            // Return must not delete what cannot be taken back: where there is no Trash, Keep Both is the default.
            // Escape always cancels.
            let safe = noTrash && !merge ? buttons.firstIndex(where: { $0.1 == .keepBoth }) : 0
            alert.assignKeys(returnButton: safe, cancel: buttons.firstIndex(where: { $0.1 == .cancel }))
            alert.showsSuppressionButton = !mixed
            alert.suppressionButton?.title = String(localized: "Apply to all", comment: "Checkbox in the copy conflict dialog")
            let index = alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
            choice = buttons.indices.contains(index) ? buttons[index].1 : .cancel
            all = alert.suppressionButton?.state == .on
            if let rulePopup {
                picked = [nil, .replaceOlder, .skipSame][max(0, rulePopup.indexOfSelectedItem)]
                pickedAny = true
            }
        }
        if choice != .cancel, pickedAny {
            // A rule that only stood there from before, with Skip or Keep Both clicked, agrees to nothing.
            ruleToldNoTrash = picked == conflictRule ? ruleToldNoTrash || (noTrash && choice == .replace) : noTrash
            conflictRule = picked
        }
        if all && choice != .cancel { applyToAll.remember(choice, merge: merge, mixed: mixed, noTrash: noTrash) }
        return choice
    }

    /// Whether Replace can put `url` in a Trash, asked before the question so that it says what will happen.
    /// Only its address was looked at, so on a mounted share Return deleted the old file for good (#116).
    func hasTrash(_ url: URL) -> Bool { url.isFileURL && VolumeTrash.exists(for: url) }

    /// The question spoke of the Trash, and the disk has none after all. Nothing was deleted (#242).
    private struct NoTrash: LocalizedError {
        var errorDescription: String? { String(localized: "It was not replaced: the existing item could not be moved to the Trash, because this place has none. Nothing was deleted.") }
    }

    func removeForReplace(_ url: URL) throws {
        // As with a delete (#105): what is on a disk mounted there would go with it.
        if url.isFileURL, let disk = MountTable.disk(at: url) { throw MountedDisk(name: disk) }
        do {
            var result: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &result)
            // Undo of the copy or move puts the replaced item back.
            if let result, url.isFileURL {
                job.replaced.append(FileUndo.Step(from: url, to: result as URL))
                PutBack.shared.remember([(from: url, trashed: result as URL)])
            }
        } catch let error as CocoaError where error.code == .featureUnsupported {
            // The volume has no Trash (most network shares). Any other error (no permission, a
            // locked file) is reported instead: deleting for good is not what was asked. Nor is it
            // where the question promised the Trash.
            guard replacesForGood else { throw NoTrash() }
            var info = stat()
            let isFolder = lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
            do { try FileManager.default.removeItem(at: url) } catch {
                // A part of the folder may be gone already.
                if isFolder { throw HalfRemoved(underlying: error) }
                throw error
            }
        }
    }
    private struct HalfRemoved: Error { let underlying: Error }

    /// A hidden name in the folder of `url`, for an item that takes `url`'s place when it is complete.
    static func temporaryName(beside url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent(".bamboo-replace-\(UUID().uuidString)")
    }

    /// Replace, the last step: the old item goes to the Trash and the new one, complete under its
    /// temporary name, takes its place. If it cannot, the old item comes back.
    func swapIn(_ new: URL, for old: URL) throws {
        let fm = FileManager.default
        let trashedBefore = job.replaced.count
        do {
            try removeForReplace(old)
            try UnfinishedCopies.rename(new, to: old)
            job.arrived.append(old)
        } catch {
            if job.replaced.count > trashedBefore {
                if let step = job.replaced.last, (try? fm.moveItem(at: step.to, to: step.from)) != nil { job.replaced.removeLast() }
                throw error
            }
            let half = error as? HalfRemoved
            // Nothing happened to the old item.
            if half == nil, FileUndo.exists(old), !(error is UnfinishedCopies.NameTaken) { throw error }
            // A disk without a Trash: the old item is gone for good, so the new one stays, under a name that can be seen.
            let place = FileQueue.uniqueURL(old), reason = half?.underlying ?? error
            guard (try? UnfinishedCopies.rename(new, to: place)) != nil else { throw SafeReplace.Stranded(path: new.path, underlying: reason) }
            if place == old { job.arrived.append(old); return }
            throw SafeReplace.Stranded(path: place.path, underlying: reason)
        }
    }

    // MARK: Archives

    /// Runs a tool, stopping it when the job is cancelled. `cleanup` runs on cancel and failure.
    /// `input` goes to the tool's stdin (7-Zip reads a password there, so it never shows in `ps`).
    private func runTool(_ path: String, _ arguments: [String], environment: [String: String]? = nil,
                         input: String? = nil, cleanup: () -> Void) -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        if let environment { process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 } }
        let err = Pipe()
        process.standardError = err
        process.standardOutput = FileHandle.nullDevice
        let stdin = input.map { _ in Pipe() }
        process.standardInput = stdin ?? FileHandle.nullDevice
        do { try process.run() } catch { cleanup(); return .failed(error.localizedDescription) }
        if let stdin, let input {
            stdin.fileHandleForWriting.write(Data((input + "\n").utf8))
            try? stdin.fileHandleForWriting.close()
        }
        // Read stderr while it runs, so a chatty tool never blocks on a full pipe.
        // Written by the reader thread only; read after it finished.
        nonisolated(unsafe) var errData = Data()
        let reader = Thread { errData = err.fileHandleForReading.readDataToEndOfFile() }
        reader.start()
        while process.isRunning {
            if job.cancelRequested { process.terminate(); process.waitUntilExit(); cleanup(); return .cancelled }
            Thread.sleep(forTimeInterval: 0.2)
        }
        while !reader.isFinished { Thread.sleep(forTimeInterval: 0.02) }
        guard process.terminationStatus == 0 else {
            cleanup()
            let text = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let tool = (path as NSString).lastPathComponent
            return .failed(text.isEmpty ? String(localized: "\(tool) failed (\(process.terminationStatus))", comment: "%@ is a command-line tool such as tar or 7zz; the number is its exit status") : text)
        }
        return .ok
    }

    private func extract() -> Result {
        let archive = sources[0]
        let fm = FileManager.default
        // Unpack into a hidden folder first, then decide where the result goes.
        let work = parts.name(beside: destination.appendingPathComponent("x"))
        do { try fm.createDirectory(at: work, withIntermediateDirectories: true) } catch { return .failed(error.localizedDescription) }
        publish { $0.currentName = archive.lastPathComponent }
        let cleanup: () -> Void = { ReadOnlyTree.remove(work) }
        let ext = archive.pathExtension.lowercased()
        var result: Result = .ok
        // Every archive is parsed in the sandboxed archive service (BAM-29), never in this process:
        // 7-Zip for its formats and encrypted zips, ditto for other zips, tar for the rest.
        let session = ArchiverSession()
        defer { session.close() }
        guard session.prepare(archive, cancelled: { self.job.cancelRequested }) else {
            cleanup()
            if job.cancelRequested { return .cancelled }
            if session.lastError == ArchiverStatus.noSpace { return .failed(CocoaError(.fileWriteOutOfSpace).localizedDescription) }
            return .failed(String(localized: "The archive could not be opened."))
        }
        let sevenZipFormat = SevenZip.preferred.contains(ext)
        let isZip = ["zip", "jar"].contains(ext)
        let encrypted: Bool? = sevenZipFormat || isZip ? session.isEncrypted() : false
        if sevenZipFormat || (isZip && encrypted == true) {
            result = extractWith7Zip(session, archive, encrypted: encrypted, into: work)
        } else if isZip && encrypted == nil {
            result = .failed(String(localized: "The archive service stopped. Try again."))
        } else {
            let tool = ext == "zip" ? ArchiverTool.ditto : ArchiverTool.tar
            result = moveOut(session.extract(tool: tool, password: nil, cancelled: { self.job.cancelRequested }), to: work)
                ?? .failed(String(localized: "The archive is encrypted."))
            // A .gz, .bz2, .xz or .lzma without a tar in it is one file, which 7-Zip unpacks (#54). (Of an
            // empty one tar makes nothing and says that all is well.)
            if ArchiveFormat.mayBeSingleFile(archive) {
                var nothing = false
                if case .failed = result { nothing = true }
                if case .ok = result { nothing = (try? fm.contentsOfDirectory(atPath: work.path))?.isEmpty == true }
                if nothing { result = extractWith7Zip(session, archive, encrypted: false, into: work) }
            }
        }
        guard case .ok = result else { cleanup(); return result }
        // An archive from the internet passes its quarantine on, so an app inside it still gets
        // Gatekeeper's check. (7-Zip does not do this on its own.)
        let unmarked = Quarantine.copy(from: archive, to: work)
        if !unmarked.isEmpty {
            job.notices.append(String(localized: "These items could not be marked as downloaded, so macOS will not check them when you open them: \(SourceItems.names(unmarked))", comment: "%@ is a list of file names"))
        }
        let items = ((try? fm.contentsOfDirectory(at: work, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent != "__MACOSX" && $0.lastPathComponent != ".DS_Store" }
        do {
            if items.count == 1 {
                let target = FileQueue.uniqueURL(destination.appendingPathComponent(items[0].lastPathComponent))
                try ReadOnlyTree.move(items[0], to: target)
                cleanup()
            } else {
                try? fm.removeItem(at: work.appendingPathComponent("__MACOSX"))
                let target = FileQueue.uniqueURL(destination.appendingPathComponent(ArchiveFormat.baseName(archive)))
                try fm.moveItem(at: work, to: target)
            }
        } catch {
            cleanup()
            return .failed(error.localizedDescription)
        }
        return .ok
    }

    /// What the archive service made: moved to `work` (empty beforehand; across volumes the move is
    /// a copy). From then on it is handled like the output of any other tool, and not trusted before.
    /// nil: a password is needed.
    private func moveOut(_ outcome: ArchiverSession.Outcome, to work: URL) -> Result? {
        switch outcome {
        case .done(let output):
            let fm = FileManager.default
            // The path comes over XPC: only the service's own output folder is moved.
            guard ArchiverOutput.isServiceOutput(output) else {
                return .failed(String(localized: "The archive service stopped. Try again."))
            }
            do {
                try fm.removeItem(at: work)
                if FileIdentity(output)?.device == FileIdentity(work.deletingLastPathComponent())?.device {
                    try fm.moveItem(at: output, to: work)
                } else {
                    // To another disk a move is a copy, and it fails at the end when a read-only folder
                    // cannot be emptied (#55). The service deletes its own folder.
                    try fm.copyItem(at: output, to: work)
                }
                return .ok
            } catch { return .failed(error.localizedDescription) }
        case .cancelled: return .cancelled
        case .failed(let message): return .failed(message)
        case .needsPassword: return nil
        }
    }

    /// Extracts with 7-Zip in the archive service. An encrypted archive is tried with the saved
    /// passwords first, then the person is asked until the password fits or they cancel.
    /// 7-Zip unpacks in the service's container; what it made is moved to `work` here, and
    /// from then on it is handled like the output of any other tool (and not trusted before).
    private func extractWith7Zip(_ session: ArchiverSession, _ archive: URL, encrypted: Bool?, into work: URL) -> Result {
        guard let encrypted else { return .failed(String(localized: "The archive service stopped. Try again.")) }
        guard encrypted else {
            return moveOut(session.extract(password: nil, cancelled: { self.job.cancelRequested }), to: work)
                ?? .failed(String(localized: "The archive is encrypted."))
        }
        var useSaved = false
        DispatchQueue.main.sync { useSaved = MainActor.assumeIsolated { Settings.shared.rememberArchivePasswords } }
        var candidates = useSaved ? ArchivePasswords.all() : []
        var wrong = false
        while true {
            let password: String
            let fromKeychain = !candidates.isEmpty
            if fromKeychain {
                password = candidates.removeFirst()
            } else {
                var typed: String?
                DispatchQueue.main.sync { typed = MainActor.assumeIsolated { ArchivePasswordPrompt.forExtracting(archive, wrong: wrong) } }
                guard let typed else { return .cancelled }
                password = typed
            }
            let outcome = session.extract(password: password, cancelled: { self.job.cancelRequested })
            guard let result = moveOut(outcome, to: work) else {
                // Wrong password: the service starts the next try from an empty folder.
                if !fromKeychain { wrong = true }
                continue
            }
            // Only a password that worked is saved.
            if case .ok = result, useSaved, !fromKeychain { ArchivePasswords.remember(password) }
            return result
        }
    }

    /// Convert Image…: each picture becomes a new file beside it ("photo 2.jpg" when the name is
    /// taken); the original is never written. The service reads and writes the bytes into a
    /// temporary file, which takes its name only when it is complete.
    private func convertImages() -> Result {
        guard let options = convert else { return .failed("") }
        let fm = FileManager.default
        var errors: [String] = []
        publish { $0.totalBytes = Int64($0.sources.count) }
        for (index, src) in sources.enumerated() {
            if job.cancelRequested { return .cancelled }
            let name = src.lastPathComponent
            publish { $0.currentName = name; $0.doneBytes = Int64(index) }
            let folder = src.deletingLastPathComponent()
            let temporary = parts.name(beside: src)
            let code = DecoderClient.convertImage(src, to: temporary, format: options.format.type, quality: options.quality,
                                                  maxPixels: options.maxPixels, stripMetadata: options.stripMetadata)
            if code != 0 {
                try? fm.removeItem(at: temporary)
                errors.append("\(name): " + (code == 2
                    ? String(localized: "Skipped: animated, several pages or RAW pictures are not converted.")
                    : String(localized: "The picture could not be converted.")))
                continue
            }
            if job.cancelRequested { try? fm.removeItem(at: temporary); return .cancelled }
            let base = src.deletingPathExtension().lastPathComponent
            var target = FileQueue.uniqueURL(folder.appendingPathComponent(base + "." + options.format.fileExtension))
            // A name taken since the check is tried again; moveItem never writes over a file.
            var moved = false
            for _ in 0..<20 {
                do { try fm.moveItem(at: temporary, to: target); moved = true; break } catch {
                    if FileUndo.exists(target) { target = FileQueue.uniqueURL(target); continue }
                    errors.append("\(name): \(error.localizedDescription)")
                    break
                }
            }
            if !moved { try? fm.removeItem(at: temporary) }
        }
        publish { $0.doneBytes = $0.totalBytes }
        return errors.isEmpty ? .ok : .failed(errors.joined(separator: "\n"))
    }

    /// Items with the same name from different folders (search results, a tag): an archive holds
    /// each name once, and extracting a second one would overwrite the first (#52). Every one after the first
    /// is copied (a clone on APFS) into a temporary folder on the archive's disk as "report 2.pdf". Names that
    /// differ only in case count as the same, as they do on most disks. Links stay links.
    private func numberDuplicates() throws -> (items: [URL], staging: URL?) {
        func key(_ name: String) -> String { name.precomposedStringWithCanonicalMapping.lowercased() }
        var used = Set(sources.map { key($0.lastPathComponent) })
        guard used.count < sources.count else { return (sources, nil) }
        let fm = FileManager.default
        let staging = try stagingFolder(for: sources)
        do {
            var seen: Set<String> = []
            let items = try sources.map { src -> URL in
                let name = src.lastPathComponent
                if job.cancelRequested || seen.insert(key(name)).inserted { return src }
                let isFolder = (try? src.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true && !RemoteMerge.isPackageName(name)
                let ext = isFolder ? "" : (name as NSString).pathExtension
                let stem = ext.isEmpty ? name : (name as NSString).deletingPathExtension
                var n = 2
                var free: String { "\(stem) \(n)" + (ext.isEmpty ? "" : "." + ext) }
                while !used.insert(key(free)).inserted { n += 1 }
                let copy = staging.appendingPathComponent(free)
                try fm.copyItem(at: src, to: copy)
                return copy
            }
            return (items, staging)
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
    }

    /// A new empty folder on the disk of the archive for what is put together before packing. Never
    /// inside a folder that is being packed: that one would be copied into itself.
    private func stagingFolder(for sources: [URL]) throws -> URL {
        let fm = FileManager.default
        let folder = (try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true))
            ?? fm.temporaryDirectory.appendingPathComponent("bamboo-zip-\(UUID().uuidString)")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let real = folder.resolvingSymlinksInPath().path + "/"
        guard !sources.contains(where: { real.hasPrefix($0.resolvingSymlinksInPath().path + "/") }) else {
            try? fm.removeItem(at: folder)
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: destination.path])
        }
        return folder
    }

    private func compress() -> Result {
        let sources: [URL], duplicates: URL?
        do { (sources, duplicates) = try numberDuplicates() } catch { return .failed(error.localizedDescription) }
        defer { if let duplicates { try? FileManager.default.removeItem(at: duplicates) } }
        if job.cancelRequested { return .cancelled }
        let name = sources.count == 1 ? sources[0].lastPathComponent : String(localized: "Archive", comment: "Name of a new archive made from several items")
        if format == .sevenZip || password != nil || split != .none {
            guard let tool = SevenZip.path else { return .failed(String(localized: "7-Zip is missing from the app.")) }
            let kind: ArchiveFormat = format.canEncrypt ? format : .sevenZip
            let fm = FileManager.default
            // A split archive is name.7z.001, .002…: the first part must not clash with anything either.
            // Every part: 7-Zip and `cut` write over a part that is already there, and a failed
            // job removes all parts of that name, so a stale name.7z.002 must count as taken too.
            let present = ((try? fm.contentsOfDirectory(atPath: destination.path)) ?? []).map { $0.lowercased() }
            func taken(_ url: URL) -> Bool {
                let prefix = url.lastPathComponent.lowercased() + "."
                return FileUndo.exists(url) || present.contains {
                    $0.hasPrefix(prefix) && $0.count == prefix.count + 3 && $0.dropFirst(prefix.count).allSatisfy(\.isNumber)
                }
            }
            var out = destination.appendingPathComponent(name + "." + kind.fileExtension)
            var n = 2
            while taken(out) {
                out = destination.appendingPathComponent("\(name) \(n)." + kind.fileExtension)
                n += 1
            }
            publish { [out] in $0.currentName = out.lastPathComponent }
            var args = ["a", kind == .zip ? "-tzip" : "-t7z", "-bso0", "-bsp0", "-xr!.DS_Store"]
            // Links as links, like in the other formats. Without it the archive got whatever they
            // point to, also from outside of what was chosen, and one broken link failed all of it (#51).
            args.append("-snl")
            if password != nil {
                args.append("-p")
                if kind == .zip { args.append("-mem=AES256") } else if encryptNames { args.append("-mhe=on") }
            }
            if case .size(let bytes) = split { args.append("-v\(bytes)b") }
            // Full paths: 7-Zip stores each item under its own name, without the folders above it.
            args += ["--", out.path] + sources.map(\.path)
            let removeParts: () -> Void = {
                try? fm.removeItem(at: out)
                for i in 1...999 {
                    let part = URL(fileURLWithPath: out.path + String(format: ".%03d", i))
                    guard fm.fileExists(atPath: part.path) else { break }
                    try? fm.removeItem(at: part)
                }
            }
            let result = runTool(tool, args, input: password, cleanup: removeParts)
            guard case .ok = result, case .parts(let count) = split else { return result }
            // A given number of parts: the archive's bytes cut into equal pieces, which is all a
            // 7-Zip volume is, so 7-Zip and Bamboo put them back together.
            do { try Self.cut(out, into: count) } catch { removeParts(); return .failed(error.localizedDescription) }
            return .ok
        }
        if format != .zip {
            let out = FileQueue.uniqueURL(destination.appendingPathComponent(name + "." + format.fileExtension))
            publish { [out] in $0.currentName = out.lastPathComponent }
            var args = ["-c"] + format.tarOptions + ["-f", out.path]
            // "./name": a file called "--use-compress-program=..." must stay a file name for tar.
            for src in sources { args += ["-C", src.deletingLastPathComponent().path, "./" + src.lastPathComponent] }
            // COPYFILE_DISABLE: no ._ AppleDouble files, so the archive is clean on Linux and Windows.
            return runTool("/usr/bin/tar", args, environment: ["COPYFILE_DISABLE": "1"]) { try? FileManager.default.removeItem(at: out) }
        }
        let zip = FileQueue.uniqueURL(destination.appendingPathComponent(name).appendingPathExtension("zip"))
        publish { $0.currentName = zip.lastPathComponent }
        let args: [String]
        var staging: URL?
        if sources.count == 1 {
            args = ["-c", "-k", "--sequesterRsrc", "--keepParent", sources[0].path, zip.path]
        } else {
            // ditto takes one source: stage copies of the items in a temporary folder on the archive's
            // disk. Links would not do: ditto stores a link as a link, so the archive held
            // nothing but links. On APFS the copies are clones, instant and taking no space.
            let tmp: URL
            do { tmp = try stagingFolder(for: sources) } catch { return .failed(error.localizedDescription) }
            staging = tmp
            // The folder's name is the one the archive holds its items in.
            let stage = tmp.appendingPathComponent(name)
            do {
                try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
                for src in sources {
                    if job.cancelRequested { try? FileManager.default.removeItem(at: tmp); return .cancelled }
                    try FileManager.default.copyItem(at: src, to: stage.appendingPathComponent(src.lastPathComponent))
                }
            } catch {
                try? FileManager.default.removeItem(at: tmp)
                return .failed(error.localizedDescription)
            }
            args = ["-c", "-k", "--sequesterRsrc", "--keepParent", stage.path, zip.path]
        }
        // The staging folder goes whatever happens. runTool reads stderr while ditto runs and
        // waits for it after a cancel, which the hand-made version here did not.
        defer { if let staging { try? FileManager.default.removeItem(at: staging) } }
        return runTool("/usr/bin/ditto", args) { try? FileManager.default.removeItem(at: zip) }
    }

    // MARK: Helpers

    /// Cuts a file into `count` parts named file.001, file.002… and removes the original.
    private static func cut(_ file: URL, into count: Int) throws {
        let size = (try file.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        let parts = max(1, min(count, Int(max(1, size))))
        let partSize = (size + Int64(parts) - 1) / Int64(parts)
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        for i in 1...parts {
            let part = URL(fileURLWithPath: file.path + String(format: ".%03d", i))
            FileManager.default.createFile(atPath: part.path, contents: nil)
            let output = try FileHandle(forWritingTo: part)
            var left = partSize
            while left > 0, let chunk = try input.read(upToCount: Int(min(left, 8 << 20))), !chunk.isEmpty {
                try output.write(contentsOf: chunk)
                left -= Int64(chunk.count)
            }
            try output.close()
        }
        try FileManager.default.removeItem(at: file)
    }

    func publish(_ change: @escaping @MainActor @Sendable (FileJob) -> Void) {
        let job = self.job
        DispatchQueue.main.async { MainActor.assumeIsolated { change(job) } }
    }

    static func size(of url: URL, isCancelled: () -> Bool = { false }) -> Int64 {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey]
        guard let v = try? url.resourceValues(forKeys: keys) else { return 0 }
        if v.isDirectory != true { return Int64(v.fileSize ?? 0) }
        var total: Int64 = 0
        if let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) {
            for case let child as URL in e {
                if isCancelled() { break }
                total += Int64((try? child.resourceValues(forKeys: keys))?.fileSize ?? 0)
            }
        }
        return total
    }
}

// MARK: Which file a path leads to

/// A file as the disk knows it: the disk and the file's number on it. Two paths to one item
/// (through a linked folder, or typed in other letter case) give the same identity, which
/// comparing the paths as text does not see.
struct FileIdentity: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t

    /// The item at `url`. A link at the end of the path is taken as the link itself unless
    /// `followLink` is set; links in the folders before it are always followed.
    init?(_ url: URL, followLink: Bool = false) {
        var info = stat()
        guard url.isFileURL, (followLink ? stat(url.path, &info) : lstat(url.path, &info)) == 0 else { return nil }
        device = info.st_dev
        inode = info.st_ino
    }

    /// Both exist and are one item.
    static func same(_ a: URL, _ b: URL) -> Bool {
        guard let first = FileIdentity(a), let second = FileIdentity(b) else { return false }
        return first == second
    }

    /// `folder` and every folder above it, up to the root.
    static func chain(_ folder: URL) -> [FileIdentity] {
        guard folder.isFileURL else { return [] }
        var path = folder.path
        // The real path: the folder above a linked folder is not the one its path names.
        if let real = realpath(path, nil) {
            path = String(cString: real)
            free(real)
        }
        var url = URL(fileURLWithPath: path)
        var all: [FileIdentity] = []
        while true {
            if let id = FileIdentity(url, followLink: true) { all.append(id) }
            if url.path == "/" || url.path.isEmpty { break }
            url.deleteLastPathComponent()
        }
        return all
    }
}

// MARK: Transfers with SFTP servers

/// A job's Cancel and Pause, shared between the main thread and the worker.
final class JobFlags: @unchecked Sendable {
    struct State { var cancel = false; var pause = false }
    private let state = OSAllocatedUnfairLock(initialState: State())

    var cancel: Bool {
        get { state.withLock { $0.cancel } }
        set { state.withLock { $0.cancel = newValue } }
    }
    var pause: Bool {
        get { state.withLock { $0.pause } }
        set { state.withLock { $0.pause = newValue } }
    }
}
