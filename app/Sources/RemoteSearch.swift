import Foundation

// Search by name below a folder on a server (BAM-41, part a). One loop over RemoteClient.list:
// breadth first, one folder at a time, one request at a time. Finds are handed on after every
// folder, never only at the end. No UI here and no protocol code: the caller passes `list`.
//
// S3 has no folders to walk: `runFlat` lists everything below a prefix, page after page, and takes
// the folders from the middle of the keys. It gives the same Result, State and Updates, so what
// shows them does not ask which protocol it is. There a "folder" of a Limits or an Update is a page.
//
// A search that stops early (a limit, a lost connection, Cancel) leaves a State with the folders
// not searched yet; running again with that State goes on without reporting a find twice.

enum RemoteSearch {
    /// The fixed limits of the first version, in one place. A run that is continued gets them anew.
    struct Limits: Sendable {
        var depth = 12
        var folders = 5_000
        /// S3 only: pages of 1000 keys, instead of folders.
        var pages = 200
        var results = 2_000
        /// Looked at between folders only, so a run can overrun it by up to `secondsPerFolder`.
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
        /// S3: the pages of one run are used up.
        case pageLimit
        case resultLimit
        case timeLimit
        /// One folder did not answer in time; the search stops. The second time it is skipped.
        case folderTimeout(String)
        case connection(String)
        /// FTP: the server refused a second connection for the search (421). The caller asks whether
        /// the shared connection may be used, and runs again with its `list`.
        case needsSharedConnection(String)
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
        /// S3: the page to ask for next; nil for the first one.
        fileprivate(set) var pageToken: String?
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

    /// A search that could not begin (no connection to the server): nothing was searched, the start
    /// folder is still to do, so "Continue" tries again.
    /// A search that was being continued keeps its `resume` state: the next try goes on from there.
    static func notStarted(in start: String, message: String, resume: State? = nil) -> Result {
        if let resume { return Result(outcome: .incomplete(.connection(message)), state: resume) }
        return Result(outcome: .incomplete(.connection(message)), state: State(pending: [Pending(path: start.isEmpty ? "/" : start, depth: 0)]))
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
        // Only a closing service, a lost login or a lost data connection ends the search; any other
        // reply (450, 451, 452, 550, 553 ...) is about this folder.
        case FTPError.reply(let code, _): return [421, 425, 426, 331, 332, 530].contains(code) ? .connection : .folder
        case FTPError.connection: return .connection
        case S3Error.service(_, let code, _): return code == "AccessDenied" || code == "NoSuchKey" ? .folder : .connection
        default: return .connection
        }
    }

    /// A server that does not let the search have a connection of its own (FTP 421). Thrown by `list`.
    struct ConnectionRefused: Error, Sendable {
        let message: String
    }

    /// S3: the path is a bucket itself, so a search there reads every key of it.
    static func coversWholeBucket(_ path: String) -> Bool {
        path.split(separator: "/", omittingEmptySubsequences: true).count == 1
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
    /// `abandon` runs when a listing is given up on (timeout, Cancel): the connection it waits on
    /// is to be closed, a later `list` opens a new one.
    static func run(
        query: String, in start: String, resume: State? = nil, limits: Limits = .standard, cancel: Cancel = Cancel(),
        clock: @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        abandon: @Sendable () -> Void = {},
        list: @escaping @Sendable (String) throws -> [RemoteEntry],
        update: (Update) -> Void
    ) -> Result {
        var state = resume ?? State(pending: [Pending(path: start.isEmpty ? "/" : start, depth: 0)])
        let began = clock()
        var foundNow = 0
        var foldersNow = 0

        // `head` is the first folder still to do; the array is cut once, when the state is handed out.
        var head = 0
        func finish(_ outcome: Outcome) -> Result {
            if head > 0 { state.pending.removeFirst(head); head = 0 }
            return Result(outcome: outcome, state: state)
        }

        while head < state.pending.count {
            if cancel.isCancelled { return finish(.cancelled) }
            if clock() - began >= limits.seconds { return finish(.incomplete(.timeLimit)) }
            if foldersNow >= limits.folders { return finish(.incomplete(.folderLimit)) }
            let folder = state.pending[head]

            let entries: [RemoteEntry]
            switch listWithTimeout(folder.path, seconds: limits.secondsPerFolder, cancel: cancel, list: list) {
            case .success(let e): entries = e
            case .cancelled: abandon(); return finish(.cancelled)
            case .timeout:
                abandon()
                if state.timedOut.contains(folder.path) {   // the second time: give up on this folder
                    if folder.depth == 0 { return finish(.incomplete(.startFolder(noAnswer))) }
                    state.skippedFolders.append(folder.path); head += 1; foldersNow += 1
                    continue
                }
                state.timedOut.insert(folder.path)
                return finish(.incomplete(.folderTimeout(folder.path)))
            case .failure(let error):
                if let refused = error as? ConnectionRefused { return finish(.incomplete(.needsSharedConnection(refused.message))) }
                if scope(of: error) == .folder {
                    if folder.depth == 0 { return finish(.incomplete(.startFolder(error.localizedDescription))) }
                    state.skippedFolders.append(folder.path); head += 1; foldersNow += 1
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

            head += 1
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

    /// One object of an S3 listing, its key relative to the folder searched.
    struct FlatObject: Sendable {
        let key: String
        let size: UInt64
        let modified: Date?
    }

    /// One page of keys, and the token of the next one (nil on the last).
    struct FlatPage: Sendable {
        let objects: [FlatObject]
        let next: String?
        /// The server said the list goes on but gave no way to ask for the rest.
        var cut = false
    }

    /// S3: searches every key below `start` page by page (`page` gets the continuation token).
    /// A name matches in the last part of a key (a file) and in any part before it (a folder, once,
    /// whatever number of keys lie in it). Keys with an empty or unsafe part ("dir//x") are left out.
    /// Limits: `pages`, `results`, `seconds`, and `secondsPerFolder` for one page.
    static func runFlat(
        query: String, in start: String, resume: State? = nil, limits: Limits = .standard, cancel: Cancel = Cancel(),
        clock: @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        page: @escaping @Sendable (String?) throws -> FlatPage,
        update: (Update) -> Void
    ) -> Result {
        var state = resume ?? State(pending: [Pending(path: start.isEmpty ? "/" : start, depth: 0)])
        let began = clock()
        var foundNow = 0
        var pagesNow = 0

        func finish(_ outcome: Outcome) -> Result { Result(outcome: outcome, state: state) }
        /// A problem of the first page means the folder itself cannot be searched.
        func failed(_ message: String) -> Result {
            finish(.incomplete(state.pageToken == nil ? .startFolder(message) : .connection(message)))
        }

        while !state.pending.isEmpty {
            if cancel.isCancelled { return finish(.cancelled) }
            if clock() - began >= limits.seconds { return finish(.incomplete(.timeLimit)) }
            if pagesNow >= limits.pages { return finish(.incomplete(.pageLimit)) }
            let token = state.pageToken
            let slotKey = start + "\0" + (token ?? "")

            let got: FlatPage
            switch callWithTimeout(seconds: limits.secondsPerFolder, cancel: cancel, call: { try page(token) }) {
            case .success(let p): got = p
            case .cancelled: return finish(.cancelled)
            case .timeout:
                if state.timedOut.contains(slotKey) { return failed(noAnswer) }
                state.timedOut.insert(slotKey)
                return finish(.incomplete(.folderTimeout(start)))
            case .failure(let error): return failed(error.localizedDescription)
            }
            if cancel.isCancelled { return finish(.cancelled) }

            var hits: [Hit] = []
            var full = false
            scan: for object in got.objects {
                var parts = object.key.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
                let marker = object.key.hasSuffix("/")   // "photos/2024/": a folder, no file
                if marker { parts.removeLast() }
                guard !parts.isEmpty, parts.allSatisfy(RemoteName.isSafe) else { continue }
                for (i, name) in parts.enumerated() where matches(name, query: query) {
                    let path = child(start, parts[0...i].joined(separator: "/"))
                    if state.reported.contains(path) { continue }
                    if foundNow >= limits.results { full = true; break scan }
                    let isFile = i == parts.count - 1 && !marker
                    hits.append(Hit(path: path, entry: isFile ? S3Client.file(name, size: object.size, modified: object.modified) : S3Client.folder(name)))
                    state.reported.insert(path)
                    foundNow += 1
                    state.found += 1
                }
            }
            if full {   // the page stays first in line; what was reported is not reported again
                if !hits.isEmpty { update(Update(hits: hits, found: state.found, folders: state.folders)) }
                return finish(.incomplete(.resultLimit))
            }

            if got.cut || (got.next != nil && got.next == token) {
                // "More follows" with no new token: what lies beyond is unknown, so "done" would be a lie.
                state.folders += 1
                update(Update(hits: hits, found: state.found, folders: state.folders))
                return finish(.incomplete(.connection(String(localized: "The server's list ends without a way to ask for the rest."))))
            }
            if let next = got.next { state.pageToken = next } else { state.pageToken = nil; state.pending.removeFirst() }
            state.folders += 1
            pagesNow += 1
            update(Update(hits: hits, found: state.found, folders: state.folders))
        }
        return finish(.done)
    }

    private static var noAnswer: String { String(localized: "The folder did not answer in time.") }

    private enum Listing<T: Sendable> {
        case success(T)
        case failure(Error)
        case timeout
        case cancelled
    }

    private final class Slot<T: Sendable>: @unchecked Sendable {
        let lock = NSLock()
        var value: Listing<T>?
    }

    /// The call cannot be interrupted, so a folder that does not answer is given up on: its thread
    /// is left alone and its answer, if one ever comes, is thrown away.
    private static func listWithTimeout(_ path: String, seconds: TimeInterval, cancel: Cancel, list: @escaping @Sendable (String) throws -> [RemoteEntry]) -> Listing<[RemoteEntry]> {
        callWithTimeout(seconds: seconds, cancel: cancel) { try list(path) }
    }

    private static func callWithTimeout<T: Sendable>(seconds: TimeInterval, cancel: Cancel, call: @escaping @Sendable () throws -> T) -> Listing<T> {
        let done = DispatchSemaphore(value: 0)
        let slot = Slot<T>()
        Thread.detachNewThread {
            let r: Listing<T>
            do { r = .success(try call()) } catch { r = .failure(error) }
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
