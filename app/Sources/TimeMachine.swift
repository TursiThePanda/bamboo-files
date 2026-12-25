import AppKit
import SwiftUI

/// Older copies of a file in this Mac's Time Machine backups.
///
/// A backup can only be read while it is mounted. `tmutil listbackups -m` mounts every
/// completed backup (for a network destination it first connects to the server and attaches the
/// backup disk image) and prints where each one is. It needs Full Disk Access, not root.
/// Inside a mounted backup the top level holds one folder per backed-up volume, named as the
/// volume was ("Macintosh HD - Data"); below it the paths match the volume's own.
/// Local snapshots are left out: mounting them needs root.
enum TimeMachine {
    struct Backup: Sendable { let root: URL; let date: Date }

    struct Version: Identifiable, Hashable, Sendable {
        let url: URL
        /// When the backup was made; the copy is the file as it was then.
        let backupDate: Date
        let modified: Date?
        let size: Int64?
        /// Same size and modification date as the file now. Never set for a folder: its date
        /// says nothing about what changed deeper inside.
        let isCurrent: Bool
        var id: URL { url }
    }

    enum Failure: LocalizedError {
        case noAccess, notConfigured, unreachable(String), timedOut
        var errorDescription: String? {
            switch self {
            case .noAccess: String(localized: "Reading Time Machine backups needs Full Disk Access.")
            case .notConfigured: String(localized: "This Mac has no Time Machine backups.")
            case .unreachable(let detail): String(localized: "The backups could not be opened: \(detail)")
            case .timedOut: String(localized: "The backup disk did not answer in time.")
            }
        }
    }

    /// Mounted backups are kept for the session, so a second file does not mount them again.
    /// A new backup made since shows up after Refresh.
    private static let cache = Cache()
    private actor Cache {
        private var backups: [Backup]?
        /// The mount that is running, shared: a second inspector asking meanwhile waits for it
        /// instead of starting tmutil again.
        private var mounting: Task<[Backup], Error>?

        func clear() { backups = nil }

        func get() async throws -> [Backup] {
            if let backups, backups.allSatisfy({ FileManager.default.fileExists(atPath: $0.root.path) }) { return backups }
            if let mounting { return try await mounting.value }
            let task = Task.detached { try mountBackups() }
            mounting = task
            defer { mounting = nil }
            let mounted = try await task.value
            backups = mounted
            return mounted
        }
    }

    static func versions(of url: URL, refresh: Bool = false) async throws -> [Version] {
        if refresh { await cache.clear() }
        let backups = try await cache.get()
        return try await offMain { find(url, in: backups) }
    }

    // MARK: Backups

    private static func mountBackups() throws -> [Backup] {
        let (status, output) = try run("/usr/bin/tmutil", ["listbackups", "-m"], timeout: 120)
        if output.contains("Full Disk Access") { throw Failure.noAccess }
        let backups = output.split(separator: "\n").compactMap { line -> Backup? in
            let path = line.trimmingCharacters(in: .whitespaces)
            guard path.hasPrefix("/"), let date = backupDate(path) else { return nil }
            return Backup(root: URL(fileURLWithPath: path, isDirectory: true), date: date)
        }
        if backups.isEmpty {
            if status == 0 { throw Failure.notConfigured }
            let detail = output.split(separator: "\n").first.map(String.init) ?? "tmutil \(status)"
            throw Failure.unreachable(detail)
        }
        return backups.sorted { $0.date > $1.date }
    }

    /// Backups are named by their time, "2026-12-06-130742.backup"; the last such part of the path counts.
    static func backupDate(_ path: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        for part in path.split(separator: "/").reversed() where part.hasSuffix(".backup") {
            if let date = formatter.date(from: String(part.dropLast(".backup".count))) { return date }
        }
        return nil
    }

    /// Runs a tool and gives up after `timeout` seconds: a server that went away can make tmutil
    /// wait for minutes. Without a timeout it runs until it ends or `stop` is called.
    private static func run(_ path: String, _ arguments: [String], timeout: TimeInterval?,
                            started: ((Process) -> Void)? = nil,
                            stopped: (() -> Bool)? = nil) throws -> (Int32, String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        started?(process)
        let expired = Flag()
        let deadline = DispatchWorkItem { if process.isRunning { expired.set(); process.terminate() } }
        if let timeout { DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        deadline.cancel()
        if process.terminationReason == .uncaughtSignal {
            // Only a stop the user asked for is "Stopped."; a crash or an outside kill is a failure.
            if expired.isSet { throw Failure.timedOut }
            if stopped?() == true { throw CancellationError() }
            throw Failure.unreachable("\(URL(fileURLWithPath: path).lastPathComponent): signal \(process.terminationStatus)")
        }
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    /// The running restore, so Stop can end it.
    private final class Running: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var stopped = false
        func set(_ p: Process) { lock.withLock { process = p; if stopped { p.terminate() } } }
        func stop() { lock.withLock { stopped = true; process?.terminate() } }
        var isStopped: Bool { lock.withLock { stopped } }
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func set() { lock.withLock { value = true } }
        var isSet: Bool { lock.withLock { value } }
    }

    // MARK: Versions

    /// The file's path below its volume, looked for in each backup under the folder named after
    /// the file's volume. Only when a backup has no such folder are the other volume folders
    /// tried, so a file at the same path on another backed-up disk is not taken for this one.
    private static func find(_ url: URL, in backups: [Backup]) -> [Version] {
        // A new URL: resource values are cached per URL, and "Same as now" must be now.
        let fresh = URL(fileURLWithPath: url.path)
        // Only the folder is resolved, so a symbolic link is looked up as the link it is: with
        // the whole path resolved a link listed its target's versions, and Replace put a
        // regular file where the link was. realpath also keeps "/private", as the backup does.
        guard let real = realpath(fresh.deletingLastPathComponent().path, nil) else { return [] }
        defer { free(real) }
        let path = (String(cString: real) as NSString).appendingPathComponent(fresh.lastPathComponent)
        let values = try? fresh.resourceValues(forKeys: [.volumeURLKey, .volumeNameKey, .fileSizeKey, .contentModificationDateKey, .isDirectoryKey])
        let volume = values?.volume?.path ?? "/"
        // The path must lie on the volume it is cut from; anything else would be a chopped
        // string that can match an unrelated file in the backup.
        guard volume == "/" || path.hasPrefix(volume.hasSuffix("/") ? volume : volume + "/") else { return [] }
        let isFolder = values?.isDirectory == true
        var relative = volume == "/" ? path : String(path.dropFirst(volume.count))
        while relative.hasPrefix("/") { relative.removeFirst() }
        guard !relative.isEmpty else { return [] }
        let now = values
        // The startup disk is backed up as its data volume, "Macintosh HD - Data".
        let names: Set<String> = values?.volumeName.map { volume == "/" ? [$0, "\($0) - Data"] : [$0] } ?? []

        var versions: [Version] = []
        for backup in backups {
            let all = (try? FileManager.default.contentsOfDirectory(at: backup.root, includingPropertiesForKeys: nil)) ?? []
            let matching = all.filter { names.contains($0.lastPathComponent) }
            let volumes = matching.isEmpty ? all : matching
            for folder in volumes {
                let candidate = folder.appendingPathComponent(relative)
                guard let v = try? candidate.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { continue }
                let size = v.fileSize.map(Int64.init)
                let current = !isFolder && size == now?.fileSize.map(Int64.init) && v.contentModificationDate == now?.contentModificationDate
                versions.append(Version(url: candidate, backupDate: backup.date, modified: v.contentModificationDate,
                                        size: size, isCurrent: current))
                break
            }
        }
        // A folder has no size, and its date changes only when something is added, removed or
        // renamed directly in it. Files edited in place leave it as it was, so every backup that
        // holds the folder is listed, and none is called "Same as now".
        if isFolder { return versions }
        // Backups that hold the same copy collapse into the newest of them.
        var seen = Set<String>()
        return versions.filter { v in
            seen.insert("\(v.size ?? -1)|\(v.modified?.timeIntervalSince1970 ?? 0)").inserted
        }
    }

    // MARK: Restore

    /// "report (6. 12. 2026 13.07).txt" beside the file, numbered if that name is taken.
    static func copyName(for url: URL, date: Date) -> URL {
        let stamp = DateFormatter.localizedString(from: date, dateStyle: .short, timeStyle: .short)
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: ".")
        let ext = url.pathExtension
        let base = url.deletingPathExtension().lastPathComponent + " (\(stamp))"
        let folder = url.deletingLastPathComponent()
        var n = 1
        while true {
            let name = (n == 1 ? base : "\(base) \(n)") + (ext.isEmpty ? "" : ".\(ext)")
            let candidate = folder.appendingPathComponent(name)
            if !FileUndo.exists(candidate) { return candidate }
            n += 1
        }
    }

    /// tmutil restore copies like Finder does: backup-only metadata is dropped. A large file from
    /// a network backup can take long, so there is no time limit; cancelling the task stops it.
    /// Whatever a failed or stopped restore wrote is removed.
    static func restore(_ version: Version, to destination: URL) async throws {
        let running = Running()
        let (status, output, wrote) = try await withTaskCancellationHandler {
            try await offMain { () throws -> (Int32, String, Bool) in
                // Checked just before tmutil writes: something may have taken the name since.
                guard !FileUndo.exists(destination) else { throw Failure.unreachable(destination.lastPathComponent) }
                do {
                    let (status, output) = try run("/usr/bin/tmutil", ["restore", version.url.path, destination.path],
                                                   timeout: nil, started: { running.set($0) },
                                                   stopped: { running.isStopped })
                    return (status, output, true)
                } catch {
                    // Stopped: the name was free before, so what is there now is the partial copy.
                    if FileUndo.exists(destination) { try? FileManager.default.removeItem(at: destination) }
                    throw error
                }
            }
        } onCancel: { running.stop() }
        guard status == 0, FileUndo.exists(destination) else {
            if wrote, FileUndo.exists(destination) { try? FileManager.default.removeItem(at: destination) }
            throw Failure.unreachable(output.split(separator: "\n").last.map(String.init) ?? "tmutil \(status)")
        }
    }
}

/// The restore that is running. Kept outside the view: folding the section takes the view and
/// its state away while tmutil still runs, and unfolded again it must show "Restoring…" and Stop
/// and keep the rows off, not let a second restore start beside the first.
@MainActor
final class TimeMachineWork: ObservableObject {
    static let shared = TimeMachineWork()
    @Published var task: Task<Void, Never>?
    /// The file whose versions the context menu asked for: the section for it loads at once.
    @Published var wanted: URL?

    /// "Show Older Versions": opens the preview pane on the file with the Time Machine section
    /// unfolded; the section reads the versions as soon as it shows that file.
    func show(_ item: FileItem, in tab: TabModel) {
        let defaults = UserDefaults.standard
        let folded = (defaults.string(forKey: "inspectorFolded") ?? "").split(separator: ",").filter { $0 != "timemachine" }
        defaults.set(folded.joined(separator: ","), forKey: "inspectorFolded")
        defaults.set(true, forKey: "showPreview")
        tab.selection = [item.url]
        wanted = item.url
    }
}

/// The Time Machine section of the inspector: nothing happens until asked, because mounting a
/// network backup takes seconds and wakes the server.
///
/// The view stays when another file is selected, so every result carries the file it is for:
/// versions of the previous file must never be shown, restored or used to replace the new one.
struct TimeMachineView: View {
    let url: URL
    let reload: () -> Void
    @State private var state: LoadState = .idle
    @State private var replacing: TimeMachine.Version?
    @State private var message: String?
    @State private var shown = Shown()
    @State private var loadTask: Task<Void, Never>?
    @ObservedObject private var work = TimeMachineWork.shared

    /// `needsAccess`: the failure is missing Full Disk Access, which the user can turn on.
    private enum LoadState { case idle, loading, loaded(URL, [TimeMachine.Version]), failed(String, needsAccess: Bool) }

    /// The file the section shows now, read by tasks that finish after a new selection.
    @MainActor private final class Shown { var url: URL? }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch state {
            case .idle:
                Button("Show Versions") { load(refresh: false) }
            case .loading:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Opening the backups…").foregroundStyle(.secondary)
                }
            case .failed(let text, let needsAccess):
                Text(text).font(.callout).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                if needsAccess {
                    // The same page the Trash sends to.
                    Button("Open Full Disk Access Settings") { TrashStore.openFullDiskAccessSettings() }
                }
                Button("Try Again") { load(refresh: true) }
            case .loaded(let file, let versions):
                if versions.isEmpty {
                    Text("No backup holds this file.").foregroundStyle(.secondary)
                } else {
                    ForEach(versions) { row($0, of: file) }
                }
                Button("Refresh") { load(refresh: true) }.controlSize(.small).disabled(work.task != nil)
            }
            if work.task != nil {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Restoring…").foregroundStyle(.secondary)
                    Button("Stop") { work.task?.cancel() }.controlSize(.small)
                }
            }
            if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: url) {
            shown.url = url
            loadTask?.cancel()
            loadTask = nil
            state = .idle
            message = nil
            startIfWanted()
        }
        .onChange(of: work.wanted) { _, _ in startIfWanted() }
        .confirmationDialog(replaceTitle, isPresented: Binding(get: { replacing != nil }, set: { if !$0 { replacing = nil } })) {
            // Not styled destructive: Replace is what the user asked for, and it can be undone.
            Button("Replace") { if let v = replacing, case .loaded(let file, _) = state { replace(file, with: v) } }
        } message: {
            Text("The file now in its place goes to the Trash.")
        }
        .onChange(of: message) { _, text in if let text { AccessibilityNotification.Announcement(text).post() } }
    }

    private var replaceTitle: String {
        guard let v = replacing, case .loaded(let file, _) = state else { return "" }
        return String(localized: "Replace “\(file.lastPathComponent)” with the version from \(Format.date.string(from: v.backupDate))?")
    }

    private func row(_ v: TimeMachine.Version, of file: URL) -> some View {
        let date = Format.date.string(from: v.backupDate)
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(date)
                Group {
                    if v.isCurrent {
                        Text("Same as now")
                    } else if let size = v.size {
                        Text(Format.size.string(fromByteCount: size))
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button { NSWorkspace.shared.open(v.url) } label: { Image(systemName: "eye") }
                .help("Open this version")
                .accessibilityLabel(String(localized: "Open the version from \(date)"))
            Button { restoreCopy(file, v) } label: { Image(systemName: "doc.on.doc") }
                .help("Restore as a copy beside the file")
                .accessibilityLabel(String(localized: "Restore the version from \(date) as a copy"))
            Button { replacing = v } label: { Image(systemName: "clock.arrow.circlepath") }
                .help("Replace the file with this version")
                .accessibilityLabel(String(localized: "Replace the file with the version from \(date)"))
                .disabled(v.isCurrent)
        }
        .buttonStyle(.borderless)
        .disabled(work.task != nil)
        .padding(.vertical, 3)
    }

    private func startIfWanted() {
        guard work.wanted == url else { return }
        work.wanted = nil
        load(refresh: false)
    }

    private func load(refresh: Bool) {
        let file = url
        state = .loading
        message = nil
        loadTask?.cancel()
        loadTask = Task {
            let result: LoadState
            do {
                result = .loaded(file, try await TimeMachine.versions(of: file, refresh: refresh))
            } catch {
                var needsAccess = false
                if case TimeMachine.Failure.noAccess = error { needsAccess = true }
                result = .failed(error.localizedDescription, needsAccess: needsAccess)
            }
            guard !Task.isCancelled, shown.url == file else { return }
            state = result
            loadTask = nil
        }
    }

    private func restoreCopy(_ file: URL, _ v: TimeMachine.Version) {
        let target = TimeMachine.copyName(for: file, date: v.backupDate)
        // The window the restore is started in: a long one may end with another window in front.
        let undo = FileUndo.current
        perform(file) {
            try await TimeMachine.restore(v, to: target)
            FileUndo.created([target], action: String(localized: "Restore", comment: "Undo action name (Edit > Undo Restore)"), in: undo)
            return String(localized: "Restored as “\(target.lastPathComponent)”.")
        }
    }

    private func replace(_ original: URL, with v: TimeMachine.Version) {
        let undo = FileUndo.current
        perform(original) {
            // Restore beside the file first, so a failed restore leaves the file untouched.
            let temporary = TimeMachine.copyName(for: original, date: v.backupDate)
            try await TimeMachine.restore(v, to: temporary)
            var trashed: NSURL?
            do {
                try FileManager.default.trashItem(at: original, resultingItemURL: &trashed)
            } catch {
                // A disk without a Trash: the file stays, and the old version is there as a copy.
                FileUndo.created([temporary], action: String(localized: "Restore", comment: "Undo action name (Edit > Undo Restore)"), in: undo)
                return String(localized: "The file could not be moved to the Trash, so the old version was restored as “\(temporary.lastPathComponent)”.")
            }
            do {
                try FileManager.default.moveItem(at: temporary, to: original)
                if let trashed { PutBack.shared.remember([(from: original, trashed: trashed as URL)]) }
            } catch {
                // Something took the name in between (a sync client, an editor saving). The old
                // version stays beside as a copy; the file goes back from the Trash if it can.
                FileUndo.created([temporary], action: String(localized: "Restore", comment: "Undo action name (Edit > Undo Restore)"), in: undo)
                if let trashed, !FileUndo.exists(original),
                   (try? FileManager.default.moveItem(at: trashed as URL, to: original)) != nil {
                    return String(localized: "The file could not be replaced, so the old version was restored as “\(temporary.lastPathComponent)”.")
                }
                return String(localized: "The file could not be replaced. The old version was restored as “\(temporary.lastPathComponent)”, and the file that was in its place is in the Trash.")
            }
            if let trashed {
                FileUndo.replaced(original, trashed: trashed as URL, action: String(localized: "Replace", comment: "Undo action name (Edit > Undo Replace)"), in: undo)
            }
            return String(localized: "Replaced with the version from \(Format.date.string(from: v.backupDate)).")
        }
    }

    private func perform(_ file: URL, _ job: @escaping @MainActor () async throws -> String) {
        guard work.task == nil else { return }
        let work = work
        work.task = Task {
            let text: String
            do { text = try await job() } catch is CancellationError {
                text = String(localized: "Stopped.")
            } catch {
                text = error.localizedDescription
            }
            work.task = nil
            reload()
            guard shown.url == file else { return }
            message = text
            if case .loaded = state { load(refresh: false) }
        }
    }
}
