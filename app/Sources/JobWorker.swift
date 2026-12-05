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
    var finishedBytes: Int64 = 0
    var currentBytes: Int64 = 0
    private var lastUpdate = Date.distantPast
    var startTime = Date()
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

    func copy(_ src: URL, to dst: URL) throws {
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

    func report(force: Bool) {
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

    func resolveConflict(_ target: URL) -> ConflictChoice {
        if let all = applyToAll { return all }
        var choice = ConflictChoice.cancel
        var all = false
        let several = sources.count > 1
        DispatchQueue.main.sync {
            let alert = NSAlert()
            let name = target.lastPathComponent
            let folder = target.deletingLastPathComponent().lastPathComponent
            alert.messageText = String(localized: "“\(name)” already exists in \(folder).", comment: "Copy conflict; first %@ is a file name, second a folder name")
            alert.informativeText = String(localized: "Replacing it moves the existing item to the Trash where the disk has one.")
            alert.addButton(withTitle: String(localized: "Replace"))
            alert.addButton(withTitle: String(localized: "Keep Both"))
            // With one item Skip and Cancel are the same thing, and alerts keep to three buttons.
            if several { alert.addButton(withTitle: String(localized: "Skip")) }
            alert.addButton(withTitle: String(localized: "Cancel"))
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = String(localized: "Apply to all", comment: "Checkbox in the copy conflict dialog")
            switch alert.runModal() {
            case .alertFirstButtonReturn: choice = .replace
            case .alertSecondButtonReturn: choice = .keepBoth
            case .alertThirdButtonReturn: choice = several ? .skip : .cancel
            default: choice = .cancel
            }
            all = alert.suppressionButton?.state == .on
        }
        if all && choice != .cancel { applyToAll = choice }
        return choice
    }

    func removeForReplace(_ url: URL) throws {
        do {
            var result: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &result)
            // Undo of the copy or move puts the replaced item back.
            if let result, url.isFileURL { job.replaced.append(FileUndo.Step(from: url, to: result as URL)) }
        } catch {
            try FileManager.default.removeItem(at: url)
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
            publish { [out] in $0.currentName = out.lastPathComponent }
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

    func publish(_ change: @escaping @MainActor @Sendable (FileJob) -> Void) {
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
