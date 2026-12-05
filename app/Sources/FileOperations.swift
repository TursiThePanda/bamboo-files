import AppKit
import Combine
import os

/// A copy, move or compress job in the queue.
@MainActor
final class FileJob: ObservableObject, Identifiable {
    enum Kind { case copy, move, compress, extract }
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
    /// Write over an item of the same name without asking (an edited server file going back).
    nonisolated(unsafe) var overwrite = false
    @Published var state: State = .waiting
    @Published var totalBytes: Int64 = 0
    @Published var doneBytes: Int64 = 0
    @Published var currentName = ""
    @Published var bytesPerSecond: Double = 0

    /// Called once when the job ends; true when it finished without errors.
    var onFinish: (@MainActor (Bool) -> Void)?

    /// Local items the job copied or moved, for Edit > Undo. Written by the worker thread
    /// before the job finishes, read on the main thread after.
    nonisolated(unsafe) var transfers: [FileUndo.Step] = []

    /// Set from the queue window, read in the worker's loops. Behind a lock: as plain stored
    /// properties they were data races the optimiser could turn into a loop that never sees
    /// Cancel.
    private nonisolated let flags = JobFlags()
    nonisolated var cancelRequested: Bool {
        get { flags.get(\.cancel) }
        set { flags.set(\.cancel, newValue) }
    }
    nonisolated var pauseRequested: Bool {
        get { flags.get(\.pause) }
        set { flags.set(\.pause, newValue) }
    }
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
            case .copy: return String(localized: "Copying “\(name)” to \(folder)", comment: "Progress line; first %@ is a file name, second the destination folder")
            case .move: return String(localized: "Moving “\(name)” to \(folder)", comment: "Progress line; first %@ is a file name, second the destination folder")
            case .compress:
                return password == nil
                    ? String(localized: "Compressing “\(name)” to \(formatName)", comment: "Progress line; second %@ is an archive format such as ZIP or 7z")
                    : String(localized: "Compressing “\(name)” to \(formatName) with a password", comment: "Progress line; second %@ is an archive format such as ZIP or 7z")
            case .extract: return String(localized: "Extracting “\(name)”", comment: "Progress line; %@ is an archive name")
            }
        }
        let count = sources.count
        switch kind {
        case .copy: return String(localized: "Copying \(count) items to \(folder)", comment: "Progress line; %@ is the destination folder")
        case .move: return String(localized: "Moving \(count) items to \(folder)", comment: "Progress line; %@ is the destination folder")
        case .compress:
            return password == nil
                ? String(localized: "Compressing \(count) items to \(formatName)", comment: "Progress line; %@ is an archive format such as ZIP or 7z")
                : String(localized: "Compressing \(count) items to \(formatName) with a password", comment: "Progress line; %@ is an archive format such as ZIP or 7z")
        case .extract: return String(localized: "Extracting \(count) items", comment: "Progress line")
        }
    }

    var fraction: Double { totalBytes > 0 ? min(1, Double(doneBytes) / Double(totalBytes)) : 0 }
    var isFinished: Bool {
        switch state {
        case .done, .cancelled, .failed: return true
        default: return false
        }
    }
}

/// What to do when the destination already has an item with the same name.
enum ConflictChoice { case replace, keepBoth, skip, cancel }

/// Runs jobs one at a time on a background thread.
@MainActor
final class FileQueue: ObservableObject {
    static let shared = FileQueue()
    @Published private(set) var jobs: [FileJob] = []
    private var running = false

    var visibleJobs: [FileJob] { jobs.filter { !$0.isFinished } }

    func copy(_ urls: [URL], to folder: URL, then: (@MainActor (Bool) -> Void)? = nil) { enqueue(.copy, urls, folder, then) }
    func move(_ urls: [URL], to folder: URL) { enqueue(.move, urls, folder, nil) }

    /// Sends an edited local copy back over the server file of the same name, without the
    /// conflict dialog.
    func uploadReplacing(_ local: URL, toFolder folder: URL, then: (@MainActor (Bool) -> Void)? = nil) {
        enqueue(.copy, [local], folder, then, overwrite: true)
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

    /// Extracts each archive next to itself (or into `folder`); one item comes out as it is,
    /// several go into a folder named after the archive.
    func extract(_ urls: [URL], to folder: URL? = nil) {
        for url in urls where ArchiveFormat.isArchive(url) {
            enqueue(.extract, [url], folder ?? url.deletingLastPathComponent(), { ok in
                if ok && Settings.shared.trashArchiveAfterExtract { FileQueue.trash(ArchiveFormat.parts(of: url)) }
            })
        }
    }

    private func enqueue(_ kind: FileJob.Kind, _ urls: [URL], _ folder: URL, _ then: (@MainActor (Bool) -> Void)?,
                         format: ArchiveFormat = .zip, password: String? = nil, split: ArchiveSplit = .none,
                         overwrite: Bool = false) {
        let dest = folder.normalized
        let sources = urls.filter { src in
            // Never copy a folder into itself (also on a server: same address prefix).
            !(dest.absoluteString + "/").hasPrefix(src.normalized.absoluteString + "/")
        }
        guard !sources.isEmpty else { then?(false); return }
        let job = FileJob(kind: kind, sources: sources, destination: dest)
        job.format = format
        job.password = password
        job.split = split
        job.overwrite = overwrite
        job.encryptNames = Settings.shared.encryptArchiveNames
        job.onFinish = then
        jobs.append(job)
        runNext()
    }

    func clearFinished() { jobs.removeAll { $0.isFinished } }

    /// Pause or resume from the queue window. A job that has not started yet goes back to
    /// waiting when resumed; marking it running would leave it with no worker for ever.
    func setPaused(_ job: FileJob, _ paused: Bool) {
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

    private func runNext() {
        guard !running, let job = jobs.first(where: { $0.state == .waiting }) else { return }
        running = true
        job.started = true
        job.state = .running
        let worker = JobWorker(job: job)
        Thread.detachNewThread {
            let result = worker.run()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    switch result {
                    case .ok: job.state = job.cancelRequested ? .cancelled : .done
                    case .cancelled: job.state = .cancelled
                    case .failed(let message): job.state = .failed(message); Alerts.error(job.title, detail: message)
                    }
                    // Server folders and phones do not report changes: reload the ones this job touched.
                    if !job.destination.isFileURL || Phones.contains(job.destination) { RemoteFiles.changed(job.destination) }
                    if job.kind == .move {
                        for src in job.sources where !src.isFileURL || Phones.contains(src) {
                            RemoteFiles.changed(src.deletingLastPathComponent())
                        }
                    }
                    if job.kind == .copy && !job.overwrite {
                        FileUndo.created(job.transfers.map(\.to), action: String(localized: "Copy", comment: "Undo action name (Edit > Undo Copy)"))
                    } else if job.kind == .move {
                        FileUndo.moved(job.transfers, action: String(localized: "Move", comment: "Undo action name (Edit > Undo Move)"))
                    }
                    job.onFinish?(job.state == .done)
                    job.onFinish = nil
                    FileQueue.shared.running = false
                    FileQueue.shared.runNext()
                    // Finished jobs leave the list after a moment.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                        MainActor.assumeIsolated {
                            if case .done = job.state { FileQueue.shared.jobs.removeAll { $0.id == job.id } }
                        }
                    }
                }
            }
        }
    }

    // MARK: Simple operations that need no queue

    /// Moves items to the Trash. Volumes without a Trash (most network shares) ask before deleting for good.
    static func trash(_ urls: [URL]) {
        if let first = urls.first, !first.isFileURL { RemoteFiles.delete(urls); return }
        if let first = urls.first, TrashStore.shared.contains(first.deletingLastPathComponent()) {
            TrashStore.deletePermanently(urls)
            return
        }
        var noTrash: [URL] = []
        var trashed: [FileUndo.Step] = []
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
                Alerts.error(String(localized: "Could not move \(url.lastPathComponent) to the Trash", comment: "%@ is a file name"), error)
            }
        }
        FileUndo.moved(trashed, action: String(localized: "Move to Trash", comment: "Undo action name (Edit > Undo Move to Trash)"))
        guard !noTrash.isEmpty else { return }
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = noTrash.count == 1
            ? String(localized: "Delete “\(noTrash[0].lastPathComponent)” permanently?", comment: "%@ is a file name")
            : String(localized: "Delete \(noTrash.count) items permanently?")
        alert.informativeText = String(localized: "This location has no Trash. The items cannot be restored.")
        alert.addButton(withTitle: String(localized: "Delete", comment: "Button that deletes files"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        // The person asked for the Trash, not for this: the delete is marked as destructive.
        alert.buttons[0].hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        // Usually on a network share: off the main thread, so the window does not wait for it.
        Task.detached(priority: .userInitiated) {
            for url in noTrash {
                do { try FileManager.default.removeItem(at: url) } catch {
                    await MainActor.run { Alerts.error(String(localized: "Could not delete \(url.lastPathComponent)", comment: "%@ is a file name"), error) }
                }
            }
        }
    }

    static func newFolder(in folder: URL) -> URL? {
        let url = uniqueURL(folder.appendingPathComponent(String(localized: "New Folder", comment: "Name of a newly created folder")))
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            FileUndo.created([url], action: String(localized: "New Folder", comment: "Undo action name (Edit > Undo New Folder)"))
            return url
        } catch {
            Alerts.error(String(localized: "Could not create a folder"), error)
            return nil
        }
    }

    static func newTextFile(in folder: URL) -> URL? {
        let url = uniqueURL(folder.appendingPathComponent(String(localized: "New Text File", comment: "Name of a newly created text file, without its .txt extension"))
            .appendingPathExtension("txt"))
        guard FileManager.default.createFile(atPath: url.path, contents: Data()) else {
            Alerts.error(String(localized: "Could not create a file in \(folder.lastPathComponent)", comment: "%@ is a folder name"))
            return nil
        }
        FileUndo.created([url], action: String(localized: "New Text File", comment: "Undo action name (Edit > Undo New Text File)"))
        return url
    }

    static func rename(_ url: URL, to name: String) -> URL? {
        if !url.isFileURL { return RemoteFiles.rename(url, to: name) }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean != url.lastPathComponent else { return nil }
        guard !clean.contains("/") else { Alerts.error(String(localized: "A name cannot contain “/”")); return nil }
        let target = url.deletingLastPathComponent().appendingPathComponent(clean)
        do {
            try FileManager.default.moveItem(at: url, to: target)
            FileUndo.moved([FileUndo.Step(from: url, to: target)], action: String(localized: "Rename", comment: "Undo action name (Edit > Undo Rename)"))
            return target
        } catch {
            Alerts.error(String(localized: "Could not rename “\(url.lastPathComponent)”", comment: "%@ is a file name"), error)
            return nil
        }
    }

    /// Copies off the main thread: instant on APFS (a clone), but minutes for a large file on a
    /// share, a phone or an exFAT stick.
    static func duplicate(_ urls: [URL]) {
        Task.detached(priority: .userInitiated) {
            var made: [URL] = []
            for url in urls {
                let original = url.deletingPathExtension().lastPathComponent
                let base = String(localized: "\(original) copy", comment: "Name of a duplicated file; %@ is the original name without its extension")
                var target = url.deletingLastPathComponent().appendingPathComponent(base)
                if !url.pathExtension.isEmpty { target.appendPathExtension(url.pathExtension) }
                target = uniqueURL(target)
                do { try FileManager.default.copyItem(at: url, to: target); made.append(target) }
                catch { await MainActor.run { Alerts.error(String(localized: "Could not duplicate \(url.lastPathComponent)", comment: "%@ is a file name"), error) } }
            }
            await MainActor.run { [made] in
                FileUndo.created(made, action: String(localized: "Duplicate", comment: "Undo action name (Edit > Undo Duplicate)"))
            }
        }
    }

    /// "name.txt" -> "name 2.txt" until the name is free.
    nonisolated static func uniqueURL(_ url: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let folder = url.deletingLastPathComponent()
        let ext = url.pathExtension
        let base = url.deletingPathExtension().lastPathComponent
        for n in 2... {
            var candidate = folder.appendingPathComponent("\(base) \(n)")
            if !ext.isEmpty { candidate.appendPathExtension(ext) }
            if !fm.fileExists(atPath: candidate.path) { return candidate }
        }
        return url
    }
}

/// The part of a job that runs off the main thread.
final class JobWorker: @unchecked Sendable {
    enum Result { case ok, cancelled, failed(String) }

    private let job: FileJob
    private let kind: FileJob.Kind
    private let sources: [URL]
    private let destination: URL
    private let format: ArchiveFormat
    private let password: String?
    private let encryptNames: Bool
    private let split: ArchiveSplit
    private var finishedBytes: Int64 = 0
    private var currentBytes: Int64 = 0
    private var lastUpdate = Date.distantPast
    private var startTime = Date()
    private var applyToAll: ConflictChoice?

    init(job: FileJob) {
        self.job = job
        self.kind = MainActor.assumeIsolated { job.kind }
        self.sources = MainActor.assumeIsolated { job.sources }
        self.destination = MainActor.assumeIsolated { job.destination }
        self.format = MainActor.assumeIsolated { job.format }
        self.password = MainActor.assumeIsolated { job.password }
        self.encryptNames = MainActor.assumeIsolated { job.encryptNames }
        self.split = MainActor.assumeIsolated { job.split }
    }

    func run() -> Result {
        if kind == .compress { return compress() }
        if kind == .extract { return extract() }
        if !destination.isFileURL || sources.contains(where: { !$0.isFileURL }) { return runRemote() }
        let fm = FileManager.default
        let destVolume = destination.volumeURL
        // Moves within one disk are a rename: instant, no bytes to count.
        let needsCopy = sources.contains { kind == .copy || $0.volumeURL != destVolume }
        if needsCopy {
            let total = sources.reduce(Int64(0)) { $0 + Self.size(of: $1) }
            publish { $0.totalBytes = total }
        }
        startTime = Date()
        var errors: [String] = []

        for src in sources {
            if job.cancelRequested { return .cancelled }
            var target = destination.appendingPathComponent(src.lastPathComponent)
            if target.standardizedFileURL == src.standardizedFileURL {
                // Copy onto itself (same folder): make a copy next to it, like Finder.
                if kind == .move { continue }
                target = FileQueue.uniqueURL(target)
            } else if fm.fileExists(atPath: target.path) {
                switch resolveConflict(target) {
                case .skip: continue
                case .cancel: return .cancelled
                case .keepBoth: target = FileQueue.uniqueURL(target)
                case .replace:
                    do { try removeForReplace(target) } catch { errors.append("\(target.lastPathComponent): \(error.localizedDescription)"); continue }
                }
            }
            publish { $0.currentName = src.lastPathComponent }
            do {
                if kind == .move && src.volumeURL == destVolume {
                    try fm.moveItem(at: src, to: target)
                    job.transfers.append(FileUndo.Step(from: src, to: target))
                } else {
                    let size = Self.size(of: src)
                    try copy(src, to: target)
                    if job.cancelRequested {
                        try? fm.removeItem(at: target)
                        return .cancelled
                    }
                    if kind == .move { try fm.removeItem(at: src) }
                    job.transfers.append(FileUndo.Step(from: src, to: target))
                    finishedBytes += size
                    currentBytes = 0
                    report(force: true)
                }
            } catch {
                errors.append("\(src.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return errors.isEmpty ? .ok : .failed(errors.joined(separator: "\n"))
    }

    // MARK: Copy with progress (copyfile clones on APFS and keeps all metadata)

    private func copy(_ src: URL, to dst: URL) throws {
        let state = copyfile_state_alloc()
        defer { copyfile_state_free(state) }
        let context = Unmanaged.passUnretained(self).toOpaque()
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), context)
        let callback: copyfile_callback_t = { what, stage, state, _, _, ctx in
            guard let ctx else { return COPYFILE_CONTINUE }
            let worker = Unmanaged<JobWorker>.fromOpaque(ctx).takeUnretainedValue()
            return worker.progress(what: what, stage: stage, state: state)
        }
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(callback, to: UnsafeRawPointer.self))
        // A phone (MTP) keeps file contents only. Droidmount's file system accepts permissions
        // and extended attributes and drops them, so copies to a phone send the data alone, and
        // copies from it take the data and dates (there is nothing else to read).
        let flags: copyfile_flags_t
        if Phones.contains(dst) {
            flags = copyfile_flags_t(COPYFILE_DATA | COPYFILE_RECURSIVE)
        } else if Phones.contains(src) {
            flags = copyfile_flags_t(COPYFILE_DATA | COPYFILE_STAT | COPYFILE_RECURSIVE)
        } else {
            flags = copyfile_flags_t(COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_CLONE)
        }
        let rc = copyfile(src.path, dst.path, state, flags)
        if rc != 0 && !job.cancelRequested {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }

    private var fileStartBytes: Int64 = 0

    fileprivate func progress(what: Int32, stage: Int32, state: copyfile_state_t?) -> Int32 {
        while job.pauseRequested && !job.cancelRequested { Thread.sleep(forTimeInterval: 0.2) }
        if job.cancelRequested { return COPYFILE_QUIT }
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

    private func report(force: Bool) {
        let now = Date()
        guard force || now.timeIntervalSince(lastUpdate) > 0.1 else { return }
        lastUpdate = now
        let done = finishedBytes + currentBytes
        let speed = Double(done) / max(0.001, now.timeIntervalSince(startTime))
        publish {
            $0.doneBytes = done
            $0.bytesPerSecond = speed
        }
        if force { fileStartBytes = 0 }
    }

    // MARK: Conflicts

    private func resolveConflict(_ target: URL) -> ConflictChoice {
        if let all = applyToAll { return all }
        var choice = ConflictChoice.cancel
        var all = false
        DispatchQueue.main.sync {
            let alert = NSAlert()
            let name = target.lastPathComponent
            let folder = target.deletingLastPathComponent().lastPathComponent
            alert.messageText = String(localized: "“\(name)” already exists in \(folder).", comment: "Copy conflict; first %@ is a file name, second a folder name")
            alert.informativeText = String(localized: "Replacing it moves the existing item to the Trash where the disk has one.")
            alert.addButton(withTitle: String(localized: "Replace"))
            alert.addButton(withTitle: String(localized: "Keep Both"))
            alert.addButton(withTitle: String(localized: "Skip"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = String(localized: "Apply to all", comment: "Checkbox in the copy conflict dialog")
            switch alert.runModal() {
            case .alertFirstButtonReturn: choice = .replace
            case .alertSecondButtonReturn: choice = .keepBoth
            case .alertThirdButtonReturn: choice = .skip
            default: choice = .cancel
            }
            all = alert.suppressionButton?.state == .on
        }
        if all && choice != .cancel { applyToAll = choice }
        return choice
    }

    private func removeForReplace(_ url: URL) throws {
        do { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
        catch { try FileManager.default.removeItem(at: url) }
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
        var errData = Data()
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
        let work = destination.appendingPathComponent(".bamboo-extract-\(UUID().uuidString)")
        do { try fm.createDirectory(at: work, withIntermediateDirectories: true) } catch { return .failed(error.localizedDescription) }
        publish { $0.currentName = archive.lastPathComponent }
        let cleanup: () -> Void = { try? fm.removeItem(at: work) }
        let ext = archive.pathExtension.lowercased()
        let result: Result
        if let sevenZip = SevenZip.path, SevenZip.preferred.contains(ext) || (["zip", "jar"].contains(ext) && SevenZip.isEncrypted(archive)) {
            result = extractWith7Zip(sevenZip, archive, into: work)
        } else if ext == "zip" {
            result = runTool("/usr/bin/ditto", ["-x", "-k", archive.path, work.path], cleanup: cleanup)
        } else {
            result = runTool("/usr/bin/tar", ["-x", "-f", archive.path, "-C", work.path], cleanup: cleanup)
        }
        guard case .ok = result else { cleanup(); return result }
        // An archive from the internet passes its quarantine on, so an app inside it still gets
        // Gatekeeper's check. (7-Zip does not do this on its own.)
        Quarantine.copy(from: archive, to: work)
        let items = ((try? fm.contentsOfDirectory(at: work, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent != "__MACOSX" && $0.lastPathComponent != ".DS_Store" }
        do {
            if items.count == 1 {
                let target = FileQueue.uniqueURL(destination.appendingPathComponent(items[0].lastPathComponent))
                try fm.moveItem(at: items[0], to: target)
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

    /// Extracts with 7-Zip. An encrypted archive is tried with the saved passwords first,
    /// then the person is asked until the password fits or they cancel.
    private func extractWith7Zip(_ tool: String, _ archive: URL, into work: URL) -> Result {
        let base = ["x", "-y", "-bso0", "-bsp0", "-o" + work.path]
        guard SevenZip.isEncrypted(archive) else {
            return runTool(tool, base + ["--", archive.path]) {}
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
            // Without -p 7-Zip reads the password from stdin.
            let result = runTool(tool, base + ["--", archive.path], input: password) {}
            if case .failed(let message) = result, message.localizedCaseInsensitiveContains("wrong password") {
                // Start the next try from an empty folder: a wrong password can leave broken files.
                for item in (try? FileManager.default.contentsOfDirectory(at: work, includingPropertiesForKeys: nil)) ?? [] {
                    try? FileManager.default.removeItem(at: item)
                }
                if !fromKeychain { wrong = true }
                continue
            }
            // Only a password that worked is saved.
            if case .ok = result, useSaved, !fromKeychain { ArchivePasswords.remember(password) }
            return result
        }
    }

    private func compress() -> Result {
        let name = sources.count == 1 ? sources[0].lastPathComponent : String(localized: "Archive", comment: "Name of a new archive made from several items")
        if format == .sevenZip || password != nil || split != .none {
            guard let tool = SevenZip.path else { return .failed(String(localized: "7-Zip is missing from the app.")) }
            let kind: ArchiveFormat = format.canEncrypt ? format : .sevenZip
            let fm = FileManager.default
            // A split archive is name.7z.001, .002…: the first part must not clash with anything either.
            var out = destination.appendingPathComponent(name + "." + kind.fileExtension)
            var n = 2
            while fm.fileExists(atPath: out.path) || fm.fileExists(atPath: out.path + ".001") {
                out = destination.appendingPathComponent("\(name) \(n)." + kind.fileExtension)
                n += 1
            }
            publish { $0.currentName = out.lastPathComponent }
            var args = ["a", kind == .zip ? "-tzip" : "-t7z", "-bso0", "-bsp0", "-xr!.DS_Store"]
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
            publish { $0.currentName = out.lastPathComponent }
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
            // ditto takes one source: stage copies of the items in a hidden folder next to the
            // archive. Links would not do: ditto stores a link as a link, so the archive held
            // nothing but links. On APFS the copies are clones, instant and taking no space.
            let tmp = destination.appendingPathComponent(".bamboo-zip-\(UUID().uuidString)")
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

    private func publish(_ change: @escaping @MainActor (FileJob) -> Void) {
        let job = self.job
        DispatchQueue.main.async { MainActor.assumeIsolated { change(job) } }
    }

    static func size(of url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey]
        guard let v = try? url.resourceValues(forKeys: keys) else { return 0 }
        if v.isDirectory != true { return Int64(v.fileSize ?? 0) }
        var total: Int64 = 0
        if let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) {
            for case let child as URL in e {
                total += Int64((try? child.resourceValues(forKeys: keys))?.fileSize ?? 0)
            }
        }
        return total
    }
}

// MARK: Transfers with SFTP servers

extension JobWorker {
    /// Upload, download, or server to server (a rename on the same server, else through a
    /// temporary local copy). Same conflict dialog, progress, pause and cancel as local copies.
    fileprivate func runRemote() -> Result {
        let fm = FileManager.default
        var clients: [String: RemoteClient] = [:]
        func client(_ url: URL) throws -> RemoteClient {
            guard let target = RemoteTarget(url) else { throw RemoteError.connection(String(localized: "Not a server address")) }
            if let c = clients[target.key] { return c }
            let c = try RemoteSessions.client(for: url)
            clients[target.key] = c
            return c
        }
        func exists(_ url: URL) -> Bool {
            url.isFileURL ? fm.fileExists(atPath: url.path) : ((try? client(url))?.exists(url.path) ?? false)
        }
        func sameServer(_ a: URL, _ b: URL) -> Bool {
            !a.isFileURL && !b.isFileURL && RemoteTarget(a)?.key == RemoteTarget(b)?.key
        }

        // Count the bytes first, for the progress bar.
        var total: Int64 = 0
        for src in sources where !(kind == .move && sameServer(src, destination)) {
            total += src.isFileURL ? Self.size(of: src) : ((try? remoteSize(try client(src), src.path)) ?? 0)
        }
        publish { $0.totalBytes = total }
        startTime = Date()
        var errors: [String] = []

        for src in sources {
            if job.cancelRequested { return .cancelled }
            if !src.isFileURL, !RemoteName.isSafe(src.lastPathComponent) {
                errors.append(String(localized: "“\(src.lastPathComponent)”: not a name Bamboo will copy", comment: "%@ is a file name on a server"))
                continue
            }
            var target = destination.appendingPathComponent(src.lastPathComponent).normalized
            if target == src.normalized {
                if kind == .move { continue }
                target = uniqueTarget(target, client: try? client(target))
            } else if !job.overwrite, exists(target) {
                switch resolveConflict(target) {
                case .skip: continue
                case .cancel: return .cancelled
                case .keepBoth: target = uniqueTarget(target, client: try? client(target))
                case .replace:
                    do {
                        if target.isFileURL { try removeForReplace(target) } else { try client(target).removeRecursively(target.path) }
                    } catch { errors.append("\(target.lastPathComponent): \(error.localizedDescription)"); continue }
                }
            }
            publish { $0.currentName = src.lastPathComponent }
            do {
                if kind == .move && sameServer(src, target) {
                    try client(src).rename(src.path, to: target.path)
                    continue
                }
                switch (src.isFileURL, target.isFileURL) {
                case (true, false):
                    try upload(src, client(target), target.path)
                case (false, true):
                    try download(client(src), src.path, target)
                case (false, false):
                    // Server to server: through a temporary local copy.
                    let tmp = fm.temporaryDirectory.appendingPathComponent("bamboo-\(UUID().uuidString)")
                    try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
                    defer { try? fm.removeItem(at: tmp) }
                    let local = tmp.appendingPathComponent(src.lastPathComponent)
                    try download(client(src), src.path, local, counting: false)
                    try upload(local, client(target), target.path)
                default:
                    try copy(src, to: target)
                }
                if job.cancelRequested {
                    if target.isFileURL { try? fm.removeItem(at: target) } else { try? client(target).removeRecursively(target.path) }
                    return .cancelled
                }
                if kind == .move {
                    if src.isFileURL { try fm.removeItem(at: src) } else { try client(src).removeRecursively(src.path) }
                }
            } catch {
                if job.cancelRequested { return .cancelled }
                errors.append("\(src.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return errors.isEmpty ? .ok : .failed(errors.joined(separator: "\n"))
    }

    /// Folders nested deeper than this are a link pointing at its own parent, not real data.
    private static let maxDepth = 100

    private static func checkDepth(_ path: String) throws {
        if path.split(separator: "/").count > maxDepth {
            throw RemoteError.unexpected(String(localized: "folders nested more than \(maxDepth) deep (a link to itself?): \(path)", comment: "The number is a folder depth; %@ is a path"))
        }
    }

    private func remoteSize(_ client: RemoteClient, _ path: String) throws -> Int64 {
        try Self.checkDepth(path)
        let attrs = try client.stat(path)
        guard attrs.isDirectory else { return Int64(attrs.size ?? 0) }
        var total: Int64 = 0
        for entry in try client.list(path) {
            total += entry.attributes.isDirectory ? try remoteSize(client, path + "/" + entry.name) : Int64(entry.attributes.size ?? 0)
        }
        return total
    }

    private func uniqueTarget(_ url: URL, client: RemoteClient?) -> URL {
        if url.isFileURL { return FileQueue.uniqueURL(url) }
        guard let client else { return url }
        let folder = url.deletingLastPathComponent().normalized
        let path = RemoteFiles.uniquePath(client, folder.path, url.lastPathComponent)
        return folder.appendingPathComponent((path as NSString).lastPathComponent)
    }

    /// Progress inside one file; returns false when the job was cancelled.
    private func fileProgress(_ done: Int64) -> Bool {
        while job.pauseRequested && !job.cancelRequested { Thread.sleep(forTimeInterval: 0.2) }
        currentBytes = done
        report(force: false)
        return !job.cancelRequested
    }

    private func fileDone(_ size: Int64) {
        finishedBytes += size
        currentBytes = 0
        report(force: true)
    }

    private func upload(_ local: URL, _ client: RemoteClient, _ remote: String, inFolder: Bool = false) throws {
        let fm = FileManager.default
        let attrs = try? fm.attributesOfItem(atPath: local.path)
        // Links inside a folder are skipped: following one would upload whatever it points at,
        // even ~/.ssh, from a folder that only looks harmless (one extracted from an archive, say).
        // A link picked on its own is meant, and uploads what it points to.
        if inFolder, attrs?[.type] as? FileAttributeType == .typeSymbolicLink { return }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: local.path, isDirectory: &isDir) else { return }
        let mode = (attrs?[.posixPermissions] as? NSNumber)?.uint32Value ?? (isDir.boolValue ? 0o755 : 0o644)
        if isDir.boolValue {
            if !client.exists(remote) { try client.makeDirectory(remote) }
            if client.hasPermissions { try? client.setPermissions(remote, mode) }
            for child in try fm.contentsOfDirectory(at: local, includingPropertiesForKeys: nil) {
                if job.cancelRequested { return }
                try upload(child, client, remote + "/" + child.lastPathComponent, inFolder: true)
            }
        } else {
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            try client.upload(local, to: remote, mode: mode & 0o7777) { fileProgress($0) }
            if !job.cancelRequested { fileDone(size) }
        }
    }

    private func download(_ client: RemoteClient, _ remote: String, _ local: URL, counting: Bool = true) throws {
        try Self.checkDepth(remote)
        let fm = FileManager.default
        let attrs = try client.stat(remote)
        if attrs.isDirectory {
            try fm.createDirectory(at: local, withIntermediateDirectories: true)
            for entry in try client.list(remote) {
                if job.cancelRequested { return }
                // The clients already drop unsafe names; checked again here, where it matters.
                guard RemoteName.isSafe(entry.name) else { continue }
                let child = local.appendingPathComponent(entry.name)
                guard child.isInside(local) else { continue }
                try download(client, remote + "/" + entry.name, child, counting: counting)
            }
        } else {
            try client.download(remote, to: local) { counting ? fileProgress($0) : !job.cancelRequested }
            if job.cancelRequested { return }
            if counting { fileDone(Int64(attrs.size ?? 0)) }
        }
        // Downloaded from a server: Gatekeeper asks before it runs, as for Safari's downloads.
        // Folders too, since an app is a folder. (Their contents were marked one by one above.)
        Quarantine.mark(local, recursive: false)
        // Keep the server's date and permissions on the copy, but never set-id bits or write
        // access for others: those are the server's to want, not ours to give.
        var keep: [FileAttributeKey: Any] = [:]
        if let date = attrs.modified { keep[.modificationDate] = date }
        if client.hasPermissions, let mode = attrs.permissions { keep[.posixPermissions] = NSNumber(value: mode & 0o0755) }
        try? fm.setAttributes(keep, ofItemAtPath: local.path)
    }
}

/// A job's Cancel and Pause, shared between the main thread and the worker.
final class JobFlags: Sendable {
    struct State { var cancel = false; var pause = false }
    private let state = OSAllocatedUnfairLock(initialState: State())

    func get(_ key: KeyPath<State, Bool> & Sendable) -> Bool { state.withLock { $0[keyPath: key] } }
    func set(_ key: WritableKeyPath<State, Bool> & Sendable, _ value: Bool) { state.withLock { $0[keyPath: key] = value } }
}
