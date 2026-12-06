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
        /// Same size and modification date as the file now.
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
        var backups: [Backup]?
        func get() -> [Backup]? { backups }
        func set(_ b: [Backup]?) { backups = b }
    }

    static func versions(of url: URL, refresh: Bool = false) async throws -> [Version] {
        if refresh { await cache.set(nil) }
        let backups: [Backup]
        if let cached = await cache.get(), cached.allSatisfy({ FileManager.default.fileExists(atPath: $0.root.path) }) {
            backups = cached
        } else {
            backups = try await Task.detached(priority: .userInitiated) { try mountBackups() }.value
            await cache.set(backups)
        }
        return await Task.detached(priority: .userInitiated) { find(url, in: backups) }.value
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

    /// Runs a tool and gives up after `timeout` seconds: a server that went away can make tmutil wait for minutes.
    private static func run(_ path: String, _ arguments: [String], timeout: TimeInterval) throws -> (Int32, String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let deadline = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        deadline.cancel()
        if process.terminationReason == .uncaughtSignal { throw Failure.timedOut }
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    // MARK: Versions

    /// The file's path below its volume, tried under every volume folder of every backup.
    private static func find(_ url: URL, in backups: [Backup]) -> [Version] {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        let volume = (try? url.resourceValues(forKeys: [.volumeURLKey]))?.volume?.path ?? "/"
        var relative = volume == "/" ? path : String(path.dropFirst(volume.count))
        while relative.hasPrefix("/") { relative.removeFirst() }
        guard !relative.isEmpty else { return [] }
        let now = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])

        var versions: [Version] = []
        for backup in backups {
            let volumes = (try? FileManager.default.contentsOfDirectory(at: backup.root, includingPropertiesForKeys: nil)) ?? []
            for folder in volumes {
                let candidate = folder.appendingPathComponent(relative)
                guard let v = try? candidate.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { continue }
                let size = v.fileSize.map(Int64.init)
                let current = size == now?.fileSize.map(Int64.init) && v.contentModificationDate == now?.contentModificationDate
                versions.append(Version(url: candidate, backupDate: backup.date, modified: v.contentModificationDate,
                                        size: size, isCurrent: current))
                break
            }
        }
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
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            n += 1
        }
    }

    /// tmutil restore copies like Finder does: backup-only metadata is dropped.
    static func restore(_ version: Version, to destination: URL) async throws {
        let (status, output) = try await Task.detached(priority: .userInitiated) {
            try run("/usr/bin/tmutil", ["restore", version.url.path, destination.path], timeout: 600)
        }.value
        guard status == 0, FileManager.default.fileExists(atPath: destination.path) else {
            throw Failure.unreachable(output.split(separator: "\n").last.map(String.init) ?? "tmutil \(status)")
        }
    }
}

/// The Time Machine section of the inspector: nothing happens until asked, because mounting a
/// network backup takes seconds and wakes the server.
struct TimeMachineView: View {
    let url: URL
    let reload: () -> Void
    @State private var state: LoadState = .idle
    @State private var busy = false
    @State private var replacing: TimeMachine.Version?
    @State private var message: String?

    private enum LoadState { case idle, loading, loaded([TimeMachine.Version]), failed(String) }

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
            case .failed(let text):
                Text(text).font(.callout).foregroundStyle(.red)
                Button("Try Again") { load(refresh: true) }
            case .loaded(let versions):
                if versions.isEmpty {
                    Text("No backup holds this file.").foregroundStyle(.secondary)
                } else {
                    ForEach(versions) { row($0) }
                }
                Button("Refresh") { load(refresh: true) }.controlSize(.small)
            }
            if let message { Text(message).font(.callout).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .disabled(busy)
        .task(id: url) { state = .idle; message = nil }
        .confirmationDialog(replaceTitle, isPresented: Binding(get: { replacing != nil }, set: { if !$0 { replacing = nil } })) {
            Button("Replace", role: .destructive) { if let v = replacing { replace(with: v) } }
        } message: {
            Text("The file now in its place goes to the Trash.")
        }
    }

    private var replaceTitle: String {
        guard let v = replacing else { return "" }
        return String(localized: "Replace “\(url.lastPathComponent)” with the version from \(Format.date.string(from: v.backupDate))?")
    }

    private func row(_ v: TimeMachine.Version) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(Format.date.string(from: v.backupDate))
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
            Button { restoreCopy(v) } label: { Image(systemName: "doc.on.doc") }
                .help("Restore as a copy beside the file")
            Button { replacing = v } label: { Image(systemName: "clock.arrow.circlepath") }
                .help("Replace the file with this version")
                .disabled(v.isCurrent)
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 3)
    }

    private func load(refresh: Bool) {
        state = .loading
        message = nil
        Task {
            do {
                state = .loaded(try await TimeMachine.versions(of: url, refresh: refresh))
            } catch {
                state = .failed(error.localizedDescription)
            }
        }
    }

    private func restoreCopy(_ v: TimeMachine.Version) {
        let target = TimeMachine.copyName(for: url, date: v.backupDate)
        perform {
            try await TimeMachine.restore(v, to: target)
            return String(localized: "Restored as “\(target.lastPathComponent)”.")
        }
    }

    private func replace(with v: TimeMachine.Version) {
        let original = url
        perform {
            // Restore beside the file first, so a failed restore leaves the file untouched.
            let temporary = TimeMachine.copyName(for: original, date: v.backupDate)
            try await TimeMachine.restore(v, to: temporary)
            try FileManager.default.trashItem(at: original, resultingItemURL: nil)
            try FileManager.default.moveItem(at: temporary, to: original)
            return String(localized: "Replaced with the version from \(Format.date.string(from: v.backupDate)).")
        }
    }

    private func perform(_ work: @escaping @MainActor () async throws -> String) {
        busy = true
        Task {
            do { message = try await work() } catch { message = error.localizedDescription }
            busy = false
            reload()
            if case .loaded = state { load(refresh: false) }
        }
    }
}
