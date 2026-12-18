import Combine
import Foundation

// What a tab keeps of a search on a server (BAM-41, part c): the finds so far, the progress, how it
// ended, and the way to go on. The search itself is RemoteSearch, run on a thread of its own; this
// class takes its updates onto the main thread and drops those of a search that has been replaced
// or ended. No views and no protocol code here: the owner passes a `Runner`.

@MainActor
final class ServerSearch: ObservableObject {
    /// Runs one search to its end (blocking): the query, where to resume, Cancel, and where the
    /// updates go. The connection of a search is its own and is closed when the runner returns.
    typealias Runner = @Sendable (_ query: String, _ resume: RemoteSearch.State?, _ cancel: RemoteSearch.Cancel,
                                  _ update: @Sendable (RemoteSearch.Update) -> Void) -> RemoteSearch.Result

    enum Phase {
        case idle
        case running
        /// Cancel was asked for; the search ends between two folders.
        case cancelling
        case finished(RemoteSearch.Result)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var hits: [RemoteSearch.Hit] = []
    @Published private(set) var found = 0
    @Published private(set) var folders = 0
    /// S3 lists pages of keys, not folders: the status line says so.
    private(set) var countsPages = false
    private(set) var query = ""

    /// Counts the searches (and the continuations) of this model; an answer that carries another number is stale.
    private(set) var generation = 0
    /// The folder the finds belong to; nil only in tests.
    private(set) var scope: URL?
    nonisolated(unsafe) private var cancelFlag: RemoteSearch.Cancel?
    private var make: ((Bool) -> Runner)?
    private var confirmShared: (@MainActor (String) -> Bool)?
    /// The search goes on over the connection the panels use (FTP, after the server refused a second one).
    private var shared = false

    deinit { cancelFlag?.cancel() }

    var isRunning: Bool {
        switch phase {
        case .running, .cancelling: return true
        default: return false
        }
    }

    /// What the last search left, when it ended.
    var result: RemoteSearch.Result? {
        if case .finished(let r) = phase { return r }
        return nil
    }

    /// "Continue" only where it makes sense: something is left to search, and a folder that cannot
    /// be read at all is not a thing to continue.
    var canContinue: Bool {
        guard let result, result.canContinue else { return false }
        if case .incomplete(.startFolder) = result.outcome { return false }
        return true
    }

    /// A new search: the old one is cancelled and its late answers are thrown away.
    /// `make(shared)` gives the runner; `confirmShared` is asked when an FTP server refuses a second
    /// connection, and says whether the connection of the panels may be used.
    func start(query: String, scope: URL? = nil, countsPages: Bool, make: @escaping (Bool) -> Runner, confirmShared: @escaping @MainActor (String) -> Bool) {
        abort()
        self.query = query
        self.scope = scope
        self.countsPages = countsPages
        self.make = make
        self.confirmShared = confirmShared
        shared = false
        launch(resume: nil)
    }

    /// Goes on with what was left (after a limit, an error or Cancel); finds are not reported twice.
    func continueSearch() {
        guard canContinue, let result else { return }
        launch(resume: result.state)
    }

    /// Stops the search; what was found stays.
    func cancel() {
        guard case .running = phase else { return }
        phase = .cancelling
        cancelFlag?.cancel()
    }

    /// The search is over for good (the user left the folder, ended it, or closed the tab): the
    /// search is cancelled, its answers are dropped and so are the finds.
    func reset() {
        abort()
        phase = .idle
        hits = []
        found = 0
        folders = 0
        make = nil
        confirmShared = nil
        query = ""
        scope = nil
    }

    /// The text of the search field changed. Finds stay while the new text still contains the
    /// searched one (the list only narrows); otherwise the search belongs to a text that is gone:
    /// it is ended and its finds and its Continue are dropped.
    func textChanged(to text: String) {
        if case .idle = phase, hits.isEmpty { return }
        if !Self.narrows(query, to: text) { reset() }
    }

    /// What Esc does now: a running search is cancelled (its finds stay); a second Esc, while it is
    /// still cancelling (or connecting), or Esc with no search running, ends the search at once.
    enum EscapeStep: Equatable { case cancel, end }
    var escapeStep: EscapeStep {
        if case .running = phase { return .cancel }
        return .end
    }

    /// The finds below one folder are replaced (a rename or a delete there changed them), unless the
    /// search they were read for is not the one that runs now (`generation` was taken before the wait).
    /// `names` are the entries now in that folder: finds deeper below it survive only inside a name that
    /// is still there (a folder that was deleted or renamed takes its finds with it).
    func replaceHits(inFolder folder: String, with new: [RemoteSearch.Hit], names: Set<String>? = nil, ifGeneration expected: Int? = nil) {
        if let expected, expected != generation { return }
        let keep = hits.filter { Self.keepsHit($0.path, whenFolderChanged: folder, names: names) }
        hits = keep + new
    }

    /// Does a find stay after `folder` was read again? Not when it lies directly in it (the new read
    /// replaces those), nor below a subfolder of it that is no longer listed.
    static func keepsHit(_ path: String, whenFolderChanged folder: String, names: Set<String>?) -> Bool {
        if parent(of: path) == folder { return false }
        let base = folder.hasSuffix("/") ? folder : folder + "/"
        guard let names, path.hasPrefix(base) else { return true }
        let first = path.dropFirst(base.count).split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""
        return names.contains(first)
    }

    static func parent(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "/" }
        return slash == path.startIndex ? "/" : String(path[..<slash])
    }

    // MARK: Rules (no state: the window and the tests use the same ones)

    /// The same server: protocol, user, host and port (the path is not part of it).
    static func sameServer(_ a: URL, _ b: URL) -> Bool {
        guard let x = URLComponents(url: a, resolvingAgainstBaseURL: false), let y = URLComponents(url: b, resolvingAgainstBaseURL: false) else { return false }
        return x.scheme?.lowercased() == y.scheme?.lowercased() && x.user == y.user
            && x.host?.lowercased() == y.host?.lowercased() && x.port == y.port
    }

    /// The address a saved search keeps for a folder on a server: protocol, user, host, port and path,
    /// built from the parts, so a password in the URL (or anything else) never goes with it. nil for
    /// anything that is not an SFTP, FTP or S3 address.
    static func address(of folder: URL) -> String? {
        guard let target = RemoteTarget(folder), ["sftp", "ftp", "s3"].contains(target.scheme) else { return nil }
        return target.url(path: folder.path).absoluteString
    }

    /// Do the finds of a search for `old` still hold for the text `new`? Every name that matches
    /// `new` then matches `old` too, so the finds only need narrowing.
    static func narrows(_ old: String, to new: String) -> Bool {
        let o = old.trimmingCharacters(in: .whitespaces), n = new.trimmingCharacters(in: .whitespaces)
        return !o.isEmpty && n.range(of: o, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    /// The path of a find below the searched folder; a path outside it stays as it is.
    static func relativePath(_ path: String, below scope: String) -> String {
        let base = scope.hasSuffix("/") ? scope : scope + "/"
        return path.hasPrefix(base) ? String(path.dropFirst(base.count)) : path
    }

    /// The finds the list shows for `text`: names that match, and no hidden ones unless hidden files
    /// are shown. A dot counts only in the part of the path below the searched folder, so searching
    /// inside /home/x/.config finds what is in it.
    static func shownHits(_ hits: [RemoteSearch.Hit], scope: String, text: String, showHidden: Bool) -> [RemoteSearch.Hit] {
        let query = text.trimmingCharacters(in: .whitespaces)
        return hits.filter { hit in
            guard RemoteSearch.matches(hit.entry.name, query: query) else { return false }
            if showHidden { return true }
            return !relativePath(hit.path, below: scope).split(separator: "/").contains { $0.hasPrefix(".") }
        }
    }

    // MARK: Running

    private func abort() {
        generation += 1
        cancelFlag?.cancel()
        cancelFlag = nil
    }

    private func launch(resume: RemoteSearch.State?) {
        guard let make else { return }
        generation += 1
        let mine = generation
        let cancel = RemoteSearch.Cancel()
        cancelFlag = cancel
        phase = .running
        if resume == nil { hits = []; found = 0; folders = 0 }
        let runner = make(shared)
        let query = query
        // A thread of its own: the search blocks for minutes, which the pool of Swift tasks is not for.
        let thread = Thread { [weak self] in
            let result = runner(query, resume, cancel) { update in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.receive(update, generation: mine) } }
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.finish(result, generation: mine) } }
        }
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    private func receive(_ update: RemoteSearch.Update, generation mine: Int) {
        guard mine == generation else { return }
        if !update.hits.isEmpty { hits += update.hits }
        found = update.found
        folders = update.folders
    }

    private func finish(_ result: RemoteSearch.Result, generation mine: Int) {
        guard mine == generation else { return }
        cancelFlag = nil
        found = result.state.found
        folders = result.state.folders
        if case .incomplete(.needsSharedConnection(let message)) = result.outcome, !shared, let confirmShared, confirmShared(message) {
            // The question is a modal dialog: the search may have been replaced or ended meanwhile.
            guard mine == generation else { return }
            shared = true
            launch(resume: result.state)
            return
        }
        phase = .finished(result)
    }

    // MARK: Words

    /// Why a search is incomplete, in a sentence the user can read. A limit says which; a depth
    /// limit says that deeper folders were left alone.
    static func describe(_ reason: RemoteSearch.Reason, limits: RemoteSearch.Limits = .standard) -> String {
        switch reason {
        case .depthLimit:
            return String(localized: "Folders deeper than \(limits.depth) levels were not searched.", comment: "Search on a server stopped: the depth limit")
        case .folderLimit:
            return String(localized: "The search stopped after \(limits.folders) folders.", comment: "Search on a server stopped: the folder limit")
        case .pageLimit:
            return String(localized: "The search stopped after \(limits.pages) pages of the file list (1000 files each).", comment: "Search in an S3 bucket stopped: the page limit")
        case .resultLimit:
            return String(localized: "The search stopped after \(limits.results) finds.", comment: "Search on a server stopped: the limit of finds")
        case .timeLimit:
            return String(localized: "The search stopped after \(Int(limits.seconds / 60)) minutes.", comment: "Search on a server stopped: the time limit")
        case .folderTimeout(let path):
            return String(localized: "The folder \(path) did not answer in time.", comment: "Search on a server stopped; %@ is the path of a folder")
        case .connection(let message):
            return String(localized: "The connection failed: \(message)", comment: "Search on a server stopped; %@ is the error")
        case .needsSharedConnection(let message):
            return String(localized: "The server does not allow a second connection: \(message)", comment: "Search on an FTP server stopped; %@ is the server's answer")
        case .startFolder(let message):
            return String(localized: "This folder cannot be searched: \(message)", comment: "Search on a server stopped at once; %@ is the error")
        case .skipped(let count):
            return String(localized: "\(count) folders could not be read and were skipped.", comment: "Search on a server ended; the number of folders that could not be read")
        case .skippedAndDepth(let count):
            return String(localized: "\(count) folders could not be read and were skipped; folders deeper than \(limits.depth) levels were not searched.", comment: "Search on a server ended; the number of folders that could not be read, then the depth limit")
        }
    }

    /// The line under the list: where the search is, or how it ended.
    var statusText: String { statusText(shown: hits.count) }

    /// `shown`: the finds the list shows (the number in the line must be the one in the list).
    func statusText(shown count: Int) -> String {
        let progress = countsPages
            ? String(localized: "Found \(count) · read \(folders) pages of the file list", comment: "Search on an S3 server: finds, then pages read")
            : String(localized: "Found \(count) · searched \(folders) folders", comment: "Search on a server: finds, then folders searched")
        switch phase {
        case .idle, .running: return progress
        case .cancelling: return String(localized: "Cancelling… \(progress)", comment: "Search on a server is being cancelled; %@ is the progress")
        case .finished(let r):
            switch r.outcome {
            case .done: return progress
            case .cancelled: return String(localized: "Cancelled · \(progress)", comment: "Search on a server was cancelled; %@ is the progress")
            case .incomplete(let reason):
                return String(localized: "Incomplete: \(Self.describe(reason)) \(progress)", comment: "Search on a server did not finish; first the reason, then the progress")
            }
        }
    }
}
