import Foundation

// Search by name below a folder on a server (BAM-41, part a). One loop over RemoteClient.list:
// breadth first, one folder at a time, one request at a time. Finds are handed on after every
// folder, never only at the end. No UI here and no protocol code: the caller passes `list`.
//
// A search that stops early (a limit, a lost connection, Cancel) leaves a State with the folders
// not searched yet; running again with that State goes on without reporting a find twice.

enum RemoteSearch {
    /// The fixed limits of the first version, in one place. A run that is continued gets them anew.
    struct Limits: Sendable {
        var depth = 12
        var folders = 5_000
        var results = 2_000
        var seconds: TimeInterval = 180
        var secondsPerFolder: TimeInterval = 30
        static let standard = Limits()
    }

    struct Hit: Sendable {
        let path: String
        let entry: RemoteEntry
    }

    /// What the caller gets after every folder: the finds of that folder and the totals so far.
    struct Update: Sendable {
        let hits: [Hit]
        let found: Int
        let folders: Int
    }

    enum Reason: Equatable, Sendable {
        case depthLimit
        case folderLimit
        case resultLimit
        case timeLimit
        /// One folder did not answer in time; the search stops. The second time it is skipped.
        case folderTimeout(String)
        case connection(String)
        /// The folder the search started in cannot be read: the error itself, nothing was searched.
        case startFolder(String)
        /// Folders that could not be read (permission, vanished) and were left out.
        case skipped(Int)
        /// Both: folders left out and folders below the depth limit not searched.
        case skippedAndDepth(Int)
    }

    enum Outcome: Equatable, Sendable {
        case done
        case cancelled
        case incomplete(Reason)
    }

    struct Pending: Sendable, Equatable {
        let path: String
        let depth: Int
    }

    /// Where a search stands: pass it back to carry on.
    struct State: Sendable {
        fileprivate(set) var pending: [Pending]
        fileprivate(set) var reported: Set<String> = []
        fileprivate(set) var found = 0
        fileprivate(set) var folders = 0
        fileprivate(set) var skippedFolders: [String] = []
        /// Some folder lay below the depth limit; kept over runs, so a later "done" is not a lie.
        fileprivate(set) var depthCut = false
        /// Folders that did not answer once; the second time they are skipped.
        fileprivate(set) var timedOut: Set<String> = []
    }

    struct Result: Sendable {
        let outcome: Outcome
        let state: State
        /// There is something left to search: "Continue" makes sense.
        var canContinue: Bool {
            switch outcome {
            case .done: return false
            case .cancelled, .incomplete: return !state.pending.isEmpty
            }
        }
    }

    enum ErrorScope: Equatable, Sendable {
        /// Only this folder cannot be read: skip it and go on.
        case folder
        /// The connection or the login is gone: stop, the caller may continue later.
        case connection
    }

    /// One place that says what an error of a listing means, for SFTP, FTP and S3.
    static func scope(of error: Error) -> ErrorScope {
        switch error {
        case let e as RemoteError:
            switch e {
            case .status(let code, _): return code == 6 || code == 7 ? .connection : .folder   // SFTP no connection / lost
            case .unexpected: return .folder
            case .connection: return .connection
            }
        case FTPError.reply(let code, _): return code == 550 ? .folder : .connection
        case S3Error.service(_, let code, _): return code == "AccessDenied" || code == "NoSuchKey" ? .folder : .connection
        default: return .connection
        }
    }

    /// Cancel from any thread; the search looks at it between folders.
    final class Cancel: @unchecked Sendable {
        private let lock = NSLock()
        private var flag = false
        func cancel() { lock.lock(); flag = true; lock.unlock() }
        var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return flag }
    }

    /// A name matches when it contains the query, ignoring case and accents.
    static func matches(_ name: String, query: String) -> Bool {
        !query.isEmpty && name.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    static func child(_ folder: String, _ name: String) -> String {
        folder.hasSuffix("/") ? folder + name : folder + "/" + name
    }

    /// Blocks until the search ends: call it off the main thread. `update` runs on the calling thread.
    static func run(
        query: String, in start: String, resume: State? = nil, limits: Limits = .standard, cancel: Cancel = Cancel(),
        clock: @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        list: @escaping @Sendable (String) throws -> [RemoteEntry],
        update: (Update) -> Void
    ) -> Result {
        var state = resume ?? State(pending: [Pending(path: start.isEmpty ? "/" : start, depth: 0)])
        let began = clock()
        var foundNow = 0
        var foldersNow = 0

        func finish(_ outcome: Outcome) -> Result { Result(outcome: outcome, state: state) }

        while !state.pending.isEmpty {
            if cancel.isCancelled { return finish(.cancelled) }
            if clock() - began >= limits.seconds { return finish(.incomplete(.timeLimit)) }
            if foldersNow >= limits.folders { return finish(.incomplete(.folderLimit)) }
            let folder = state.pending[0]

            let entries: [RemoteEntry]
            switch listWithTimeout(folder.path, seconds: limits.secondsPerFolder, cancel: cancel, list: list) {
            case .success(let e): entries = e
            case .cancelled: return finish(.cancelled)
            case .timeout:
                if state.timedOut.contains(folder.path) {   // the second time: give up on this folder
                    state.skippedFolders.append(folder.path); state.pending.removeFirst(); foldersNow += 1
                    continue
                }
                state.timedOut.insert(folder.path)
                return finish(.incomplete(.folderTimeout(folder.path)))
            case .failure(let error):
                if scope(of: error) == .folder {
                    if folder.depth == 0 { return finish(.incomplete(.startFolder(error.localizedDescription))) }
                    state.skippedFolders.append(folder.path); state.pending.removeFirst(); foldersNow += 1
                    continue
                }
                return finish(.incomplete(.connection(error.localizedDescription)))
            }
            // Cancelled while the server was answering: leave the folder for "Continue".
            if cancel.isCancelled { return finish(.cancelled) }

            var hits: [Hit] = []
            var children: [Pending] = []
            var full = false
            for entry in entries where RemoteName.isSafe(entry.name) {
                let path = child(folder.path, entry.name)
                if matches(entry.name, query: query), !state.reported.contains(path) {
                    if foundNow >= limits.results { full = true; break }
                    hits.append(Hit(path: path, entry: entry))
                    state.reported.insert(path)
                    foundNow += 1
                    state.found += 1
                }
                // A symlink is a find, but nothing is searched behind it.
                if entry.attributes.isDirectory, !entry.attributes.isSymlink {
                    if folder.depth + 1 > limits.depth { state.depthCut = true } else { children.append(Pending(path: path, depth: folder.depth + 1)) }
                }
            }
            if full {   // the folder stays first in line
                if !hits.isEmpty { update(Update(hits: hits, found: state.found, folders: state.folders)) }
                return finish(.incomplete(.resultLimit))
            }

            state.pending.removeFirst()
            state.pending.append(contentsOf: children)
            state.folders += 1
            foldersNow += 1
            update(Update(hits: hits, found: state.found, folders: state.folders))
        }
        let skipped = state.skippedFolders.count
        if skipped > 0 && state.depthCut { return finish(.incomplete(.skippedAndDepth(skipped))) }
        if skipped > 0 { return finish(.incomplete(.skipped(skipped))) }
        if state.depthCut { return finish(.incomplete(.depthLimit)) }
        return finish(.done)
    }

    private enum Listing {
        case success([RemoteEntry])
        case failure(Error)
        case timeout
        case cancelled
    }

    private final class Slot: @unchecked Sendable {
        let lock = NSLock()
        var value: Listing?
    }

    /// The call cannot be interrupted, so a folder that does not answer is given up on: its thread
    /// is left alone and its answer, if one ever comes, is thrown away.
    private static func listWithTimeout(_ path: String, seconds: TimeInterval, cancel: Cancel, list: @escaping @Sendable (String) throws -> [RemoteEntry]) -> Listing {
        let done = DispatchSemaphore(value: 0)
        let slot = Slot()
        Thread.detachNewThread {
            let r: Listing
            do { r = .success(try list(path)) } catch { r = .failure(error) }
            slot.lock.lock(); slot.value = r; slot.lock.unlock()
            done.signal()
        }
        // Wait in short steps so that Cancel is seen within a fraction of a second.
        let end = DispatchTime.now() + seconds
        while done.wait(timeout: min(end, .now() + 0.05)) == .timedOut {
            if cancel.isCancelled { return .cancelled }
            if DispatchTime.now() >= end { return .timeout }
        }
        slot.lock.lock(); defer { slot.lock.unlock() }
        return slot.value ?? .timeout
    }
}
