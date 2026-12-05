import AppKit
import Combine

/// A copy, move or compress job in the queue.
@MainActor
final class FileJob: ObservableObject, Identifiable {
    enum Kind { case copy, move, compress }
    enum State: Equatable { case waiting, running, paused, done, cancelled, failed(String) }

    let id = UUID()
    let kind: Kind
    let sources: [URL]
    let destination: URL
    @Published var state: State = .waiting
    @Published var totalBytes: Int64 = 0
    @Published var doneBytes: Int64 = 0
    @Published var currentName = ""
    @Published var bytesPerSecond: Double = 0

    /// Read from the worker thread.
    nonisolated(unsafe) var cancelRequested = false
    nonisolated(unsafe) var pauseRequested = false

    init(kind: Kind, sources: [URL], destination: URL) {
        self.kind = kind
        self.sources = sources
        self.destination = destination
    }

    var title: String {
        let what = sources.count == 1 ? "“\(sources[0].lastPathComponent)”" : "\(sources.count) items"
        switch kind {
        case .copy: return "Copying \(what) to \(destination.lastPathComponent)"
        case .move: return "Moving \(what) to \(destination.lastPathComponent)"
        case .compress: return "Compressing \(what)"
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

    func copy(_ urls: [URL], to folder: URL) { enqueue(.copy, urls, folder) }
    func move(_ urls: [URL], to folder: URL) { enqueue(.move, urls, folder) }
    func compress(_ urls: [URL], in folder: URL) { enqueue(.compress, urls, folder) }

    private func enqueue(_ kind: FileJob.Kind, _ urls: [URL], _ folder: URL) {
        let sources = urls.filter { src in
            // Never copy a folder into itself.
            !(folder.standardizedFileURL.path + "/").hasPrefix(src.standardizedFileURL.path + "/")
        }
        guard !sources.isEmpty else { return }
        jobs.append(FileJob(kind: kind, sources: sources, destination: folder))
        runNext()
    }

    func clearFinished() { jobs.removeAll { $0.isFinished } }

    private func runNext() {
        guard !running, let job = jobs.first(where: { $0.state == .waiting }) else { return }
        running = true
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
        if let first = urls.first, TrashStore.shared.contains(first.deletingLastPathComponent()) {
            TrashStore.deletePermanently(urls)
            return
        }
        var noTrash: [URL] = []
        for url in urls {
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            } catch {
                noTrash.append(url)
            }
        }
        guard !noTrash.isEmpty else { return }
        let alert = NSAlert()
        alert.alertStyle = .critical
        let what = noTrash.count == 1 ? "“\(noTrash[0].lastPathComponent)”" : "\(noTrash.count) items"
        alert.messageText = "Delete \(what) permanently?"
        alert.informativeText = "This location has no Trash. The items cannot be restored."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        for url in noTrash {
            do { try FileManager.default.removeItem(at: url) } catch { Alerts.error("Could not delete \(url.lastPathComponent)", error) }
        }
    }

    static func newFolder(in folder: URL) -> URL? {
        let url = uniqueURL(folder.appendingPathComponent("New Folder"))
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
            return url
        } catch {
            Alerts.error("Could not create a folder", error)
            return nil
        }
    }

    static func newTextFile(in folder: URL) -> URL? {
        let url = uniqueURL(folder.appendingPathComponent("New Text File.txt"))
        guard FileManager.default.createFile(atPath: url.path, contents: Data()) else {
            Alerts.error("Could not create a file in \(folder.lastPathComponent)")
            return nil
        }
        return url
    }

    static func rename(_ url: URL, to name: String) -> URL? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean != url.lastPathComponent else { return nil }
        guard !clean.contains("/") else { Alerts.error("A name cannot contain “/”"); return nil }
        let target = url.deletingLastPathComponent().appendingPathComponent(clean)
        do {
            try FileManager.default.moveItem(at: url, to: target)
            return target
        } catch {
            Alerts.error("Could not rename “\(url.lastPathComponent)”", error)
            return nil
        }
    }

    static func duplicate(_ urls: [URL]) {
        for url in urls {
            let base = url.deletingPathExtension().lastPathComponent + " copy"
            var target = url.deletingLastPathComponent().appendingPathComponent(base)
            if !url.pathExtension.isEmpty { target.appendPathExtension(url.pathExtension) }
            do { try FileManager.default.copyItem(at: url, to: uniqueURL(target)) }
            catch { Alerts.error("Could not duplicate \(url.lastPathComponent)", error) }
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
    }

    func run() -> Result {
        if kind == .compress { return compress() }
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
                } else {
                    let size = Self.size(of: src)
                    try copy(src, to: target)
                    if job.cancelRequested {
                        try? fm.removeItem(at: target)
                        return .cancelled
                    }
                    if kind == .move { try fm.removeItem(at: src) }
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
        let flags = copyfile_flags_t(COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_CLONE)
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
            alert.messageText = "“\(target.lastPathComponent)” already exists in \(target.deletingLastPathComponent().lastPathComponent)."
            alert.informativeText = "Replacing it moves the existing item to the Trash where the disk has one."
            alert.addButton(withTitle: "Replace")
            alert.addButton(withTitle: "Keep Both")
            alert.addButton(withTitle: "Skip")
            alert.addButton(withTitle: "Cancel")
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = "Apply to all"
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

    // MARK: Compress to zip with the system's ditto (keeps macOS metadata)

    private func compress() -> Result {
        let name = sources.count == 1 ? sources[0].lastPathComponent : "Archive"
        let zip = FileQueue.uniqueURL(destination.appendingPathComponent(name).appendingPathExtension("zip"))
        publish { $0.currentName = zip.lastPathComponent }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        if sources.count == 1 {
            process.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", sources[0].path, zip.path]
        } else {
            // ditto takes one source: stage the items as links in a temporary folder.
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let stage = tmp.appendingPathComponent("Archive")
            try? FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
            for src in sources {
                try? FileManager.default.createSymbolicLink(at: stage.appendingPathComponent(src.lastPathComponent), withDestinationURL: src)
            }
            process.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", stage.path, zip.path]
        }
        let err = Pipe()
        process.standardError = err
        do { try process.run() } catch { return .failed(error.localizedDescription) }
        while process.isRunning {
            if job.cancelRequested { process.terminate(); try? FileManager.default.removeItem(at: zip); return .cancelled }
            Thread.sleep(forTimeInterval: 0.2)
        }
        if process.terminationStatus != 0 {
            let text = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            return .failed(text.isEmpty ? "ditto failed (\(process.terminationStatus))" : text)
        }
        return .ok
    }

    // MARK: Helpers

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
