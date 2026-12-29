import AppKit
import Combine
import os

/// A copy, move or compress job in the queue.
@MainActor
final class FileJob: ObservableObject, Identifiable {
    enum Kind { case copy, move, compress, extract, convert, delete }
    /// The undo manager of the window the job was started in; its Undo step goes there.
    weak var undoManager: UndoManager?
    enum State: Equatable { case waiting, running, paused, done, cancelled, failed(String) }

    let id = UUID()
    let kind: Kind
    let sources: [URL]
    let destination: URL
    /// The format a compress job writes.
    var format: ArchiveFormat = .zip
    /// The password a compress job encrypts with (ZIP and 7z only).
    var password: String?
    /// For a 7z with a password: hide the file names too.
    var encryptNames = true
    /// Split the archive into parts of this many bytes, or into this many parts.
    var split: ArchiveSplit = .none
    /// What a convert job (Convert Image…) writes.
    var convert: ConvertOptions?
    /// Write over an item of the same name without asking (an edited server file going back).
    nonisolated(unsafe) var overwrite = false
    /// Duplicate: each source is copied beside itself, not into `destination`.
    nonisolated(unsafe) var duplicates = false
    /// Opening or saving one server file: it does not wait for a large copy (#72).
    var quick = false
    /// What to tell when the job is done although it did all it should (#80). Written by the worker only.
    nonisolated(unsafe) var notices: [String] = []
    @Published var state: State = .waiting
    @Published var totalBytes: Int64 = 0
    @Published var doneBytes: Int64 = 0
    /// Files done and in total: a delete counts those, bytes say nothing about how long it takes.
    @Published var totalItems = 0
    @Published var doneItems = 0
    @Published var currentName = ""
    @Published var bytesPerSecond: Double = 0

    /// Called once when the job ends; true when it finished without errors.
    var onFinish: (@MainActor (Bool) -> Void)?

    /// Local items the job copied or moved, for Edit > Undo. Written by the worker thread
    /// before the job finishes, read on the main thread after.
    nonisolated(unsafe) var transfers: [FileUndo.Step] = []
    /// Source folders a folder merge removed in a move; Undo makes them again.
    nonisolated(unsafe) var emptied: [FolderMerge.EmptiedFolder] = []
    /// Items that Replace moved to the Trash. Written by the worker only.
    nonisolated(unsafe) var replaced: [FileUndo.Step] = []
    /// Names where Replace put the new item in (swapIn). Written by the worker only, so the main
    /// thread asks the disk for nothing (a share that does not answer would freeze the window).
    nonisolated(unsafe) var arrived: [URL] = []
    /// What each copied item looked like when it arrived, for Undo (see FileUndo.created).
    /// Written by the worker only, so the main thread need not look at thousands of files.
    nonisolated(unsafe) var marks: [URL: FileUndo.Mark] = [:]

    /// Set from the queue window, read in the worker's loops. Behind a lock: as plain stored
    /// properties they were data races the optimiser could turn into a loop that never sees
    /// Cancel.
    private nonisolated let flags = JobFlags()
    nonisolated var cancelRequested: Bool {
        get { flags.cancel }
        set { flags.cancel = newValue }
    }
    nonisolated var pauseRequested: Bool {
        get { flags.pause }
        set { flags.pause = newValue }
    }
    /// Pause works on copies and moves, and holds back any job that has not started. The tools that
    /// pack, unpack and convert go on to their end, so those have no Pause button (#57).
    var canPause: Bool { kind == .copy || kind == .move || !started }
    /// A phone deletes a folder in one go and cannot be stopped in the middle of it.
    var canCancel: Bool { !(kind == .delete && sources.count == 1 && sources[0].isMTP) }
    /// A worker has picked the job up. Until then pausing only holds it back in the queue.
    var started = false

    init(kind: Kind, sources: [URL], destination: URL) {
        self.kind = kind
        self.sources = sources
        self.destination = destination
    }

    var title: String {
        let folder = destination.lastPathComponent
        let formatName = format.title
        if sources.count == 1 {
            let name = sources[0].lastPathComponent
            switch kind {
            case .copy where duplicates: return String(localized: "Duplicating “\(name)”", comment: "Progress line; %@ is a file name")
            case .copy: return String(localized: "Copying “\(name)” to \(folder)", comment: "Progress line; first %@ is a file name, second the destination folder")
            case .move: return String(localized: "Moving “\(name)” to \(folder)", comment: "Progress line; first %@ is a file name, second the destination folder")
            case .compress:
                return password == nil
                    ? String(localized: "Compressing “\(name)” to \(formatName)", comment: "Progress line; second %@ is an archive format such as ZIP or 7z")
                    : String(localized: "Compressing “\(name)” to \(formatName) with a password", comment: "Progress line; second %@ is an archive format such as ZIP or 7z")
            case .extract: return String(localized: "Extracting “\(name)”", comment: "Progress line; %@ is an archive name")
            case .convert: return String(localized: "Converting “\(name)”", comment: "Progress line; %@ is a picture name")
            case .delete: return String(localized: "Deleting “\(name)”", comment: "Progress line; %@ is a file name")
            }
        }
        let count = sources.count
        switch kind {
        case .copy where duplicates: return String(localized: "Duplicating \(count) items", comment: "Progress line")
        case .copy: return String(localized: "Copying \(count) items to \(folder)", comment: "Progress line; %@ is the destination folder")
        case .move: return String(localized: "Moving \(count) items to \(folder)", comment: "Progress line; %@ is the destination folder")
        case .compress:
            return password == nil
                ? String(localized: "Compressing \(count) items to \(formatName)", comment: "Progress line; %@ is an archive format such as ZIP or 7z")
                : String(localized: "Compressing \(count) items to \(formatName) with a password", comment: "Progress line; %@ is an archive format such as ZIP or 7z")
        case .extract: return String(localized: "Extracting \(count) items", comment: "Progress line")
        case .convert: return String(localized: "Converting \(count) pictures", comment: "Progress line")
        case .delete: return String(localized: "Deleting \(count) items", comment: "Progress line")
        }
    }

    var fraction: Double {
        if kind == .delete { return totalItems > 0 ? min(1, Double(doneItems) / Double(totalItems)) : 0 }
        return totalBytes > 0 ? min(1, Double(doneBytes) / Double(totalBytes)) : 0
    }
    var isFinished: Bool {
        switch state {
        case .done, .cancelled, .failed: return true
        default: return false
        }
    }
}

/// Runs jobs on background threads: one at a time, and beside it one that opens or saves a server file (#72).
@MainActor
final class FileQueue: ObservableObject {
    static let shared = FileQueue()
    @Published private(set) var jobs: [FileJob] = [] {
        // A copy to or from a phone stops its thumbnails at once, not at the next housekeeping tick.
        didSet { MTPHousekeeping.publishBusy() }
    }
    /// The job of each lane.
    private var running: FileJob?
    private var runningQuick: FileJob?
    /// How many workers are on a job, their cleaning up included. Set on the worker's own thread, so it can be
    /// asked while the main queue stands still (quitting, see `QuitGuard`).
    nonisolated static let busyWorkers = OSAllocatedUnfairLock(initialState: 0)
    nonisolated static var isWorking: Bool { busyWorkers.withLock { $0 > 0 } }

    var visibleJobs: [FileJob] { jobs.filter { !$0.isFinished } }

    func copy(_ urls: [URL], to folder: URL, then: (@MainActor (Bool) -> Void)? = nil) { enqueue(.copy, urls, folder, then) }
    func move(_ urls: [URL], to folder: URL) { enqueue(.move, urls, folder, nil) }

    /// Sends an edited local copy back over the server file of the same name, without the
    /// conflict dialog.
    func uploadReplacing(_ local: URL, toFolder folder: URL, then: (@MainActor (Bool) -> Void)? = nil) {
        enqueue(.copy, [local], folder, then, overwrite: true, quick: true)
    }
    /// Fetches one server file into Bamboo's cache, to be opened or previewed.
    func fetch(_ remote: URL, to folder: URL, then: @escaping @MainActor (Bool) -> Void) {
        enqueue(.copy, [remote], folder, then, quick: true)
    }
    func compress(_ urls: [URL], in folder: URL, format: ArchiveFormat? = nil, password: String? = nil,
                  split: ArchiveSplit = .none) {
        enqueue(.compress, urls, folder, nil, format: format ?? ArchiveFormat(rawValue: Settings.shared.archiveFormat) ?? .zip,
                password: password, split: split)
    }

    /// Compress…: asks for the format, a password and how to split, then compresses.
    func compressWithOptions(_ urls: [URL], in folder: URL) {
        guard !urls.isEmpty, let options = CompressDialog.run(count: urls.count) else { return }
        compress(urls, in: folder, format: options.format, password: options.password, split: options.split)
    }

    /// Convert Image…: asks for the format, quality and size, then writes new files beside the pictures.
    func convertImagesWithOptions(_ urls: [URL]) {
        let pictures = urls.filter(ConvertOptions.accepts)
        guard !pictures.isEmpty, let options = ConvertDialog.run(count: pictures.count) else { return }
        enqueue(.convert, pictures, pictures[0].deletingLastPathComponent(), nil, convert: options)
    }

    /// Extracts each archive next to itself (or into `folder`); one item comes out as it is,
    /// several go into a folder named after the archive.
    func extract(_ urls: [URL], to folder: URL? = nil) {
        for url in urls where ArchiveFormat.isArchive(url) {
            enqueue(.extract, [url], folder ?? url.deletingLastPathComponent(), { ok in
                if ok && Settings.shared.trashArchiveAfterExtract {
                    Task { if let parts = try? await offMainBlocking({ ArchiveFormat.parts(of: url) }) { FileQueue.trash(parts) } }
                }
            })
        }
    }

    private func enqueue(_ kind: FileJob.Kind, _ urls: [URL], _ folder: URL, _ then: (@MainActor (Bool) -> Void)?,
                         format: ArchiveFormat = .zip, password: String? = nil, split: ArchiveSplit = .none,
                         overwrite: Bool = false, convert: ConvertOptions? = nil, duplicates: Bool = false, quick: Bool = false) {
        let dest = folder.normalized
        let sources = duplicates ? urls : urls.filter { src in
            // Never copy a folder into itself (also on a server: same address prefix). This
            // sees the plain case; the worker checks again by file identity, off the main
            // thread, for a destination reached through a link or typed in other letter case.
            !(dest.absoluteString + "/").hasPrefix(src.normalized.absoluteString + "/")
        }
        guard !sources.isEmpty else { then?(false); return }
        let job = FileJob(kind: kind, sources: sources, destination: dest)
        job.format = format
        job.password = password
        job.split = split
        job.overwrite = overwrite
        job.duplicates = duplicates
        job.quick = quick
        job.convert = convert
        job.encryptNames = Settings.shared.encryptArchiveNames
        job.onFinish = then
        job.undoManager = FileUndo.current
        jobs.append(job)
        runNext()
    }

    func clearFinished() { jobs.removeAll { $0.isFinished } }
    /// Removes one finished job from the list; a running one stays.
    func remove(_ job: FileJob) { jobs.removeAll { $0 === job && $0.isFinished } }

    /// Pause or resume from the queue window. A job that has not started yet goes back to
    /// waiting when resumed; marking it running would leave it with no worker for ever.
    func setPaused(_ job: FileJob, _ paused: Bool) {
        guard job.canPause else { return }
        job.pauseRequested = paused
        if paused {
            job.state = .paused
        } else {
            job.state = job.started ? .running : .waiting
            runNext()
        }
    }

    func cancel(_ job: FileJob) {
        job.cancelRequested = true
        job.pauseRequested = false
        // No worker will ever see the flag of a job that never started.
        if !job.started {
            job.state = .cancelled
            job.onFinish?(false)
            job.onFinish = nil
        }
    }

    /// Bamboo is quitting: the last ones first, so that none of the waiting ones starts.
    func cancelAll() {
        for job in visibleJobs.reversed() { cancel(job) }
    }

    private func runNext() {
        if running == nil, let job = jobs.first(where: { $0.state == .waiting && !isQuick($0) }), keepsOrder(job),
           runningQuick.map({ Self.mayRunTogether(job, $0) }) ?? true {
            running = job
            start(job)
        }
        if runningQuick == nil, let job = jobs.first(where: { $0.state == .waiting && isQuick($0) }), keepsOrder(job),
           running.map({ Self.mayRunTogether($0, job) }) ?? true {
            runningQuick = job
            start(job)
        }
    }

    /// No job goes before one that was asked for earlier and concerns the same place: an edit saved into a
    /// folder goes before the move of that folder, and one saved after it goes after it.
    private func keepsOrder(_ job: FileJob) -> Bool {
        let quick = isQuick(job)
        return jobs.prefix { $0 !== job }.filter { $0.state == .waiting && isQuick($0) != quick }
            .allSatisfy { quick ? Self.mayRunTogether($0, job) : Self.mayRunTogether(job, $0) }
    }

    /// A phone does one thing at a time, so its files wait in line.
    private func isQuick(_ job: FileJob) -> Bool { job.quick && !(job.sources + [job.destination]).contains(where: \.isMTP) }

    /// Whether a server file may be opened or saved while `large` runs. Not beside a move that takes
    /// anything from a server or a share: an edit saved into a folder that is on its way elsewhere would be
    /// deleted with the original. And not when both touch the same place.
    private static func mayRunTogether(_ large: FileJob, _ quick: FileJob) -> Bool {
        if large.kind == .move {
            let mounts = MountTable.entries()
            let onDisks = large.sources.allSatisfy { src in
                guard src.isFileURL else { return false }
                let mount = mounts.keys.filter { $0 == "/" || src.path.hasPrefix($0 + "/") }.max { $0.count < $1.count }
                return mount.flatMap { mounts[$0] }?.from.hasPrefix("/dev/") == true
            }
            if !onDisks { return false }
        }
        func places(_ job: FileJob) -> [URL] {
            (job.sources + job.sources.map { job.destination.appendingPathComponent($0.lastPathComponent) }).filter { !$0.isFileURL }.map(\.normalized)
        }
        return !places(large).contains { a in
            places(quick).contains { b in
                a.host == b.host && (a.path == b.path || a.path.hasPrefix(b.path + "/") || b.path.hasPrefix(a.path + "/"))
            }
        }
    }

    private func start(_ job: FileJob) {
        job.started = true
        job.state = .running
        let worker = JobWorker(job: job)
        Self.busyWorkers.withLock { $0 += 1 }
        Thread.detachNewThread {
            let result = worker.run()
            Self.ended.withLock { $0.append((job, result)) }
            Self.busyWorkers.withLock { $0 -= 1 }
            DispatchQueue.main.async { MainActor.assumeIsolated { FileQueue.shared.finishEnded() } }
        }
    }

    /// Jobs whose worker is through and whose result the app has not taken yet.
    private nonisolated static let ended = OSAllocatedUnfairLock<[(FileJob, JobWorker.Result)]>(uncheckedState: [])

    /// `onlyDone`: when quitting. The main queue may stand still then, and an edit that has reached the
    /// server must not be asked about at the next start.
    func finishEnded(onlyDone: Bool = false) {
        let now = Self.ended.withLockUnchecked { list in
            let taken = list.filter { entry in if !onlyDone { return true }; if case .ok = entry.1 { return true }; return false }
            list.removeAll { entry in taken.contains { $0.0 === entry.0 } }
            return taken
        }
        for (job, result) in now { finish(job, result) }
    }

    private func finish(_ job: FileJob, _ result: JobWorker.Result) {
        switch result {
        // An edit that is on the server is sent, even if Cancel came while it took its place.
        case .ok: job.state = job.cancelRequested && !job.overwrite ? .cancelled : .done
        case .cancelled: job.state = .cancelled
        case .failed(let message): job.state = .failed(message); Alerts.error(job.title, detail: message)
        }
        if !job.notices.isEmpty { Alerts.error(job.title, detail: job.notices.joined(separator: "\n")) }
        // Server folders and phones do not report changes: reload the ones this job touched.
        if !job.destination.isFileURL || Phones.contains(job.destination) { RemoteFiles.changed(job.destination) }
        if job.kind == .move {
            for src in job.sources where !src.isFileURL || Phones.contains(src) {
                RemoteFiles.changed(src.deletingLastPathComponent())
            }
        }
        // Registered first, so in the one undo group it runs last: after the new
        // items have left, the replaced ones come back from the Trash.
        // The new file is under the name of the replaced one: the viewer is told in the same message.
        if !job.overwrite { FileUndo.moved(job.replaced, arrived: job.arrived, action: job.kind == .move ? String(localized: "Move", comment: "Undo action name (Edit > Undo Move)") : String(localized: "Copy", comment: "Undo action name (Edit > Undo Copy)"), in: job.undoManager) }
        if job.kind == .copy && !job.overwrite {
            FileUndo.created(job.transfers.map(\.to), action: job.duplicates ? String(localized: "Duplicate", comment: "Undo action name (Edit > Undo Duplicate)")
                                : String(localized: "Copy", comment: "Undo action name (Edit > Undo Copy)"), in: job.undoManager, marks: job.marks)
        } else if job.kind == .move {
            FileUndo.moved(job.transfers, emptied: job.emptied, action: String(localized: "Move", comment: "Undo action name (Edit > Undo Move)"), in: job.undoManager)
        }
        job.onFinish?(job.state == .done)
        job.onFinish = nil
        if FileQueue.shared.running === job { FileQueue.shared.running = nil }
        if FileQueue.shared.runningQuick === job { FileQueue.shared.runningQuick = nil }
        FileQueue.shared.runNext()
        // Finished jobs leave the list after a moment.
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            MainActor.assumeIsolated {
                if case .done = job.state { FileQueue.shared.jobs.removeAll { $0.id == job.id } }
            }
        }
    }

    // MARK: Deleting for good

    /// How a delete ended, for its line in the bar.
    private enum DeleteEnd: Sendable { case done, stopped, failed(String), nothing }

    /// Runs a delete with its progress in the bar. It does not wait for a copy, and it is over at once most of
    /// the time, so it shows only when it takes longer than a moment.
    private static func showingDelete<T: Sendable>(_ urls: [URL], in folder: URL,
                                                   _ work: @escaping @Sendable (_ job: FileJob, _ report: @escaping (Int, Int, String) -> Void) -> (T, DeleteEnd)) async -> T {
        let job = FileJob(kind: .delete, sources: urls, destination: folder)
        job.started = true
        job.state = .running
        let show = Task {
            try await Task.sleep(for: .milliseconds(500))
            shared.jobs.append(job)
        }
        // Quitting asks the worker to stop and waits for it, as for a copy.
        busyWorkers.withLock { $0 += 1 }
        let (result, end) = await withCheckedContinuation { (c: CheckedContinuation<(T, DeleteEnd), Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                var last = Date.distantPast
                let result = work(job) { done, total, name in
                    guard Date().timeIntervalSince(last) > 0.1 else { return }
                    last = Date()
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { job.doneItems = done; job.totalItems = total; job.currentName = name }
                    }
                }
                busyWorkers.withLock { $0 -= 1 }
                c.resume(returning: result)
            }
        }
        show.cancel()
        switch end {
        case .done: job.state = .done
        case .stopped: job.state = .cancelled
        case .failed(let why): job.state = .failed(why)
        case .nothing: job.state = .done; shared.jobs.removeAll { $0 === job }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            MainActor.assumeIsolated { if case .done = job.state { shared.jobs.removeAll { $0 === job } } }
        }
        return result
    }

    /// Deletes for good what the person agreed to delete, on this Mac's disks and on mounted shares.
    static func deleteForGood(_ urls: [URL], stillSame: (@Sendable (URL) -> Bool)?) async
        -> (deleted: [URL], kept: [String], failed: [(url: URL, error: Error)]) {
        guard let first = urls.first else { return ([], [], []) }
        return await showingDelete(urls, in: first.deletingLastPathComponent()) { job, report in
            let watch = DeleteWatch(isCancelled: { job.cancelRequested }, report: report)
            let result = FileStamp.removeChecked(urls, stillSame: stillSame, watch: watch)
            // Nothing deleted because nothing could be vouched for is not "Done"; the alert says what happened.
            let end: DeleteEnd = watch.stopped ? .stopped : !result.failed.isEmpty ? .failed(failureList(result.failed))
                : result.deleted.isEmpty ? .nothing : .done
            return (result, end)
        }
    }

    /// Deletes on a server or a phone. Returns the error that ended it; a cancelled delete is none.
    static func deleteOnServer(_ urls: [URL], in folder: URL) async -> Error? {
        await showingDelete(urls, in: folder) { job, report in
            func check() throws { if job.cancelRequested { throw CancellationError() } }
            do {
                let client = try RemoteSessions.client(for: folder)
                var total: Int? = 0
                for url in urls {
                    guard let sum = total, let steps = try client.removalSteps(url.path, check: check) else { total = nil; break }
                    total = sum + steps
                }
                var done = 0
                for url in urls {
                    try client.removeRecursively(url.path) { name in
                        try check()
                        done += 1
                        report(done, total ?? 0, name)
                    }
                }
                return (nil, .done)
            } catch is CancellationError {
                return (nil, .stopped)
            } catch {
                return (error, .failed(error.localizedDescription))
            }
        }
    }

    // MARK: Simple operations that need no queue

    /// Moves items to the Trash. Volumes without a Trash (most network shares) ask before deleting for good.
    /// `done` is called once everything has ended (also after the delete that ran off the main
    /// thread) with the items that are gone: moved to the Trash or deleted. Not the cancelled or failed ones.
    /// `stillSame`: asked off the main thread for each item of a location without a Trash, after the
    /// person said Delete (also for items in the Trash): false keeps the item (it was changed or replaced
    /// while the question was open, BAM-154) and says so.
    static func trash(_ urls: [URL], done: (@MainActor ([URL]) -> Void)? = nil, stillSame: (@Sendable (URL) -> Bool)? = nil) {
        if let first = urls.first, !first.isFileURL { RemoteFiles.delete(urls); done?([]); return }
        if MountedDisk.isAmong(urls) { done?([]); return }
        if let first = urls.first, TrashStore.shared.contains(first.deletingLastPathComponent()) {
            TrashStore.deletePermanently(urls, stillSame: stillSame, done: done)
            return
        }
        // Pressed twice while a slow disk works on the first: the second would only find nothing there.
        let urls = urls.filter { !trashing.contains($0) }
        guard let first = urls.first else { done?([]); return }
        trashing.formUnion(urls)
        // A share that does not answer, or thousands of items, must not hold the window (#107).
        let work = Task { try? await VolumeGate.shared.run(on: first, .listing) { moveToTrash(urls) } }
        FileUndo.moving(urls, Task { await work.value?.0 ?? [] }, action: String(localized: "Move to Trash", comment: "Undo action name (Edit > Undo Move to Trash)"))
        Task {
            let moved = await work.value
            trashing.subtract(urls)
            guard let (trashed, noTrash, failed) = moved else { done?([]); return }
            // The Trash of another disk does not report changes the way the home one does.
            TrashStore.shared.refresh()
            reportNotTrashed(failed)
            let removed = trashed.map(\.from)
            // Asked on a line of its own. Inside `done?(…)` the question was skipped with the rest of the
            // call when nobody passed `done`: Move to Trash on a share did nothing at all (0.9.4 to 0.10.0).
            let deleted = noTrash.isEmpty ? [] : await offerDelete(noTrash, stillSame: stillSame)
            done?(removed + deleted)
        }
    }
    /// On their way to the Trash.
    private static var trashing: Set<URL> = []

    /// The disk's part of `trash`: what went, what has no Trash to go to, and what failed.
    private nonisolated static func moveToTrash(_ urls: [URL]) -> ([FileUndo.Step], [URL], [(url: URL, error: Error)]) {
        // Quitting waits for it: the items that went would have no Put Back.
        RenameWork.shared.begin()
        defer { RenameWork.shared.end() }
        var noTrash: [URL] = []
        var trashed: [FileUndo.Step] = []
        var failed: [(url: URL, error: Error)] = []
        for url in urls {
            do {
                var result: NSURL?
                try FileManager.default.trashItem(at: url, resultingItemURL: &result)
                if let result { trashed.append(FileUndo.Step(from: url, to: result as URL)) }
            } catch let error as CocoaError where error.code == .featureUnsupported {
                // The volume has no Trash (most network shares): offer to delete for good.
                noTrash.append(url)
            } catch {
                // Anything else (no permission, a locked file) is reported; offering a permanent
                // delete for it would be wrong and usually fail the same way.
                failed.append((url, error))
            }
        }
        PutBack.shared.remember(trashed.map { (from: $0.from, trashed: $0.to) })
        return (trashed, noTrash, failed)
    }

    /// One alert for all of them: 200 locked files must not be 200 alerts.
    @MainActor
    static func reportNotTrashed(_ failed: [(url: URL, error: Error)]) {
        if failed.count == 1 {
            Alerts.error(String(localized: "Could not move \(failed[0].url.lastPathComponent) to the Trash", comment: "%@ is a file name"), failed[0].error)
        } else if !failed.isEmpty {
            Alerts.error(String(localized: "Some items could not be moved to the Trash"), detail: failureList(failed))
        }
    }

    /// For items on a disk without a Trash: asks, then deletes them for good. Returns what is gone.
    @MainActor @discardableResult
    static func offerDelete(_ noTrash: [URL], stillSame: (@Sendable (URL) -> Bool)?) async -> [URL] {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = noTrash.count == 1
            ? String(localized: "Delete “\(noTrash[0].lastPathComponent)” permanently?", comment: "%@ is a file name")
            : String(localized: "Delete \(noTrash.count) items permanently?")
        alert.informativeText = String(localized: "This location has no Trash. The items cannot be restored.")
        alert.addButton(withTitle: String(localized: "Delete", comment: "Button that deletes files"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        // Return must not delete what cannot be taken back; Escape cancels; one question at a time.
        // The person asked for the Trash, not for this: the delete is marked as destructive.
        guard DestructiveAsk.confirm(alert) else { return [] }
        // Usually on a network share: off the main thread, so the window does not wait for it.
        let (deleted, kept, failed) = await deleteForGood(noTrash, stillSame: stillSame)
        reportKept(kept)
        if failed.count == 1 {
            Alerts.error(String(localized: "Could not delete \(failed[0].url.lastPathComponent)", comment: "%@ is a file name"), failed[0].error)
        } else if !failed.isEmpty {
            Alerts.error(String(localized: "Some items could not be deleted"), detail: failureList(failed))
        }
        return deleted
    }

    /// Tells which items a delete for good left alone because they could not be vouched for (BAM-155).
    @MainActor
    static func reportKept(_ kept: [String]) {
        guard !kept.isEmpty else { return }
        Alerts.error(String(localized: "Some items were not deleted"),
                     detail: String(localized: "After the question they could not be confirmed as the same files (changed, replaced, gone or not reachable), so they were kept:") + "\n" + kept.prefix(12).joined(separator: "\n") + (kept.count > 12 ? "\n…" : ""))
    }

    /// "name: reason" lines for one alert about several items. A long list is cut: an alert
    /// taller than the screen cannot be read or closed with the mouse.
    nonisolated static func failureList(_ failed: [(url: URL, error: Error)]) -> String {
        let lines = failed.prefix(12).map { "\($0.url.lastPathComponent): \($0.error.localizedDescription)" }
        return (lines + (failed.count > 12 ? ["…"] : [])).joined(separator: "\n")
    }

    /// Makes something under a free name in `folder`, off the main thread (#107): its address and what it looks
    /// like for Undo. A name taken between the look and the making (a second press) gives the next one.
    private static func make(in folder: URL, _ name: String, isFolder: Bool) async throws -> (URL, FileUndo.Mark) {
        try await VolumeGate.shared.run(on: folder, .listing) {
            let wanted = folder.appendingPathComponent(name, isDirectory: false)
            for turn in 1... {
                let url = uniqueURL(wanted, isFolder: isFolder)
                do {
                    if isFolder { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false) }
                    else { try Data().write(to: url, options: .withoutOverwriting) }
                    // As the listing writes it: a folder's address ends in a slash, or its row would not be found.
                    let made = URL(fileURLWithPath: url.path, isDirectory: isFolder)
                    return (made, FileUndo.mark(made))
                } catch let error as CocoaError where error.code == .fileWriteFileExists && turn < 20 { continue }
            }
            throw CocoaError(.fileWriteFileExists)
        }
    }

    static func newFolder(in folder: URL) async -> URL? {
        let manager = FileUndo.current
        do {
            let (url, mark) = try await make(in: folder, String(localized: "New Folder", comment: "Name of a newly created folder"), isFolder: true)
            FileUndo.created([url], action: String(localized: "New Folder", comment: "Undo action name (Edit > Undo New Folder)"), in: manager, marks: [url: mark])
            return url
        } catch {
            Alerts.error(String(localized: "Could not create a folder"), error)
            return nil
        }
    }

    /// File > New Folder with Selection (⌃⌘N), as in Finder: a new folder beside the items,
    /// the items moved into it. One undo step takes them out again and trashes the folder, if it
    /// is empty by then.
    static func newFolder(with urls: [URL], in folder: URL) async -> URL? {
        // Pressed twice while a slow disk works on the first: the items would end up in two folders.
        let urls = urls.filter { $0.isFileURL && !gathering.contains($0) }
        guard !urls.isEmpty else { return nil }
        gathering.formUnion(urls)
        defer { gathering.subtract(urls) }
        let action = String(localized: "New Folder with Selection", comment: "Undo action name and File menu item")
        let manager = FileUndo.current
        // The mark is taken while the folder is empty: Undo trashes it only when it is empty again, so an
        // item that could not go back to its place (or one put in since) is not trashed with it.
        let target: URL, empty: FileUndo.Mark
        do {
            (target, empty) = try await make(in: folder, String(localized: "New Folder With Items", comment: "Name of a folder made from selected items"), isFolder: true)
        } catch {
            Alerts.error(String(localized: "Could not create a folder"), error)
            return nil
        }
        let steps = (try? await VolumeGate.shared.run(on: folder, .listing) { () -> [FileUndo.Step] in
            RenameWork.shared.begin()   // quitting waits for it
            defer { RenameWork.shared.end() }
            return urls.compactMap { url in
                let to = target.appendingPathComponent(url.lastPathComponent, isDirectory: false)
                return (try? FileManager.default.moveItem(at: url, to: to)) == nil ? nil : FileUndo.Step(from: url, to: to)
            }
        }) ?? []
        if steps.count < urls.count {
            Alerts.error(String(localized: "Some items could not be moved into the new folder"))
        }
        if let manager {
            // Undo runs the group backwards: the items come out first, then the folder goes.
            manager.beginUndoGrouping()
            FileUndo.created([target], action: action, in: manager, marks: [target: empty])
            FileUndo.moved(steps, action: action, in: manager)
            manager.endUndoGrouping()
            manager.setActionName(action)
        }
        return target
    }

    /// On their way into a new folder.
    private static var gathering: Set<URL> = []

    static func newTextFile(in folder: URL) async -> URL? {
        let manager = FileUndo.current
        do {
            let (url, mark) = try await make(in: folder, String(localized: "New Text File", comment: "Name of a newly created text file, without its .txt extension") + ".txt", isFolder: false)
            FileUndo.created([url], action: String(localized: "New Text File", comment: "Undo action name (Edit > Undo New Text File)"), in: manager, marks: [url: mark])
            return url
        } catch {
            Alerts.error(String(localized: "Could not create a file in \(folder.lastPathComponent)", comment: "%@ is a folder name"), error)
            return nil
        }
    }

    /// The one way a rename of an item in a pane goes, here and on servers and phones. A file that
    /// would lose or change its extension asks first; nil is also a cancelled question. The new address comes
    /// back at once and the disk works off the main thread (#107); `failed`: it kept its name after all.
    static func rename(_ url: URL, to name: String, isFolder: Bool, failed: (@MainActor () -> Void)? = nil) -> URL? {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, typed != url.lastPathComponent else { return nil }
        guard !typed.contains("/") else { Alerts.error(String(localized: "A name cannot contain “/”")); return nil }
        guard let clean = RenameExtensionAsk.resolve(old: url.lastPathComponent, new: typed, isFolder: isFolder) else { return nil }
        // Keeping the old extension can bring back the old name: that is no rename.
        guard clean != url.lastPathComponent else { return nil }
        if !url.isFileURL { return RemoteFiles.rename(url, to: clean) }
        let target = url.deletingLastPathComponent().appendingPathComponent(clean, isDirectory: url.hasDirectoryPath)
        let work = Task { () -> Result<Void, Error> in
            do {
                try await VolumeGate.shared.run(on: url, .listing) {
                    RenameWork.shared.begin()   // a rename on a share may be a copy: quitting waits for it
                    defer { RenameWork.shared.end() }
                    try FileManager.default.moveItem(at: url, to: target)
                }
                return .success(())
            } catch { return .failure(error) }
        }
        FileUndo.moving([url], Task { if case .success = await work.value { return [FileUndo.Step(from: url, to: target)] } else { return [] } },
                        action: String(localized: "Rename", comment: "Undo action name (Edit > Undo Rename)"))
        Task {
            if case .failure(let error) = await work.value {
                failed?()
                Alerts.error(String(localized: "Could not rename “\(url.lastPathComponent)”", comment: "%@ is a file name"), error)
            }
        }
        return target
    }

    /// A copy job like any other, with progress and Cancel (#60); each copy lands beside its original.
    static func duplicate(_ urls: [URL]) {
        guard let first = urls.first else { return }
        shared.enqueue(.copy, urls, first.deletingLastPathComponent(), nil, duplicates: true)
    }

    /// "name.txt" -> "name 2.txt" until the name is free. `isFolder`: nil asks the item that has the name.
    nonisolated static func uniqueURL(_ url: URL, isFolder: Bool? = nil) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let folder = url.deletingLastPathComponent()
        // What has the name is nearly always of the same sort as what wants it.
        let isFolder = isFolder ?? ((try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true)
        for n in 2... {
            let candidate = folder.appendingPathComponent(NumberedName.with(url.lastPathComponent, isFolder: isFolder, insert: " \(n)"))
            if !fm.fileExists(atPath: candidate.path) { return candidate }
        }
        return url
    }
}
