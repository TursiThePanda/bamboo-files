import Foundation
import os

/// The hidden names an upload to an SFTP or FTP server has until it is complete (#117), and what a crash or
/// a server that stopped answering left of them. `UnfinishedCopies` does the same on this Mac's disks.
///
/// Each job keeps a small file with the full address of every hidden name it has on a server right now. The
/// file goes when none is left. What is still in it is cleaned when the person opens that server the next
/// time: Bamboo never connects to a server for this alone, since that may ask for a password.
final class UnfinishedUploads {
    static let partPrefix = ".bamboo-part-", asidePrefix = ".bamboo-replaced-"
    static var notes: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(AppIdentity.id).appendingPathComponent("Unfinished Uploads")
    }

    /// `original`: the hidden item is the old one of a Replace, set aside from this address.
    struct Entry: Codable, Equatable {
        var hidden: String
        var original: String?
    }

    private let connect: (URL) throws -> RemoteClient
    private let token = UUID().uuidString.prefix(8).lowercased()
    private let note: URL
    private var number = 0
    private var entries: [Entry] = []
    private var tryLeft: URL?
    /// The folders that take uploads only. Not a note: its name has no process number.
    private let dropBoxes: URL

    init(notes: URL = UnfinishedUploads.notes, connect: @escaping (URL) throws -> RemoteClient = { try RemoteSessions.client(for: $0) }) {
        note = notes.appendingPathComponent("\(getpid())-\(token)")
        dropBoxes = notes.appendingPathComponent("Upload Only")
        self.connect = connect
    }

    // MARK: Names

    /// A hidden name beside `target`, noted before anything is sent.
    func name(beside target: URL) -> URL {
        number += 1
        let part = target.deletingLastPathComponent().appendingPathComponent("\(Self.partPrefix)\(token)-\(number)", isDirectory: false)
        add(Entry(hidden: part.absoluteString))
        return part
    }

    /// A hidden name for the old item of a Replace while the new one takes its place.
    func aside(for original: URL) -> URL {
        let aside = original.deletingLastPathComponent().appendingPathComponent("\(Self.asidePrefix)\(UUID().uuidString)", isDirectory: false)
        add(Entry(hidden: aside.absoluteString, original: original.absoluteString))
        return aside
    }

    /// The hidden name is not in use any more, or what is under it must stay.
    func settled(_ hidden: URL) {
        guard entries.contains(where: { $0.hidden == hidden.absoluteString }) else { return }
        entries.removeAll { $0.hidden == hidden.absoluteString }
        Self.write(entries, to: note)
    }

    private func add(_ entry: Entry) {
        entries.append(entry)
        Self.write(entries, to: note)
    }

    /// The job is over. What could not be removed is tried again when the server answers the next time.
    func finished() {
        if !entries.isEmpty { Self.wait(for: [note]) }
    }

    // MARK: Steps

    /// Once more on a new connection: the first call may be the one that finds the old one dead (#63).
    private func present(_ url: URL) throws -> Bool {
        do { return try connect(url).isPresent(url.path) } catch { return try connect(url).isPresent(url.path) }
    }

    /// Takes away what was sent under `url`. False when something may still be there.
    func remove(_ url: URL) -> Bool {
        guard (try? connect(url).removeRecursively(url.path)) != nil || (try? present(url)) == false else { return false }
        settled(url)
        return true
    }

    /// Gives a finished upload its name, never over an item that has it: throws `NameTaken` then.
    /// The server is asked first, because many FTP servers rename over whatever is there.
    func rename(_ part: URL, to target: URL) throws {
        var failure: Error?
        for _ in 0..<2 {
            if try present(target) {
                // After a first try: perhaps it worked and only the answer was lost.
                guard failure != nil, try !present(part) else { throw UnfinishedCopies.NameTaken(name: target.lastPathComponent) }
                return settled(part)
            }
            do {
                try connect(part).rename(part.path, to: target.path)
                return settled(part)
            } catch { failure = error }
        }
        if (try? present(part)) == false, (try? present(target)) == true { return settled(part) }
        guard let failure else { return }
        // Refused although it works in a folder above: the next upload here goes straight to its name.
        if RemoteTree.isOfOneItem(failure), let isFolder = try? connect(part).stat(part.path).isDirectory {
            Self.renames.withLock { $0[Self.place(of: target, isFolder: isFolder)] = false }
        }
        throw failure
    }

    private static func place(of target: URL, isFolder: Bool) -> String { server(of: target, isFolder: isFolder) + target.deletingLastPathComponent().path }
    private static func server(of target: URL, isFolder: Bool) -> String { (isFolder ? "d " : "f ") + (RemoteTarget(target)?.key ?? "") }

    /// What is known of folders: whether an item in them can be renamed.
    private static let renames = OSAllocatedUnfairLock(initialState: [String: Bool]())
    static func forgetForTest() { renames.withLock { $0 = [:] } }

    /// Whether a hidden name can be used in the folder of `target`. Some servers take uploads and nothing else,
    /// some refuse names with a dot in front, some rename files but no folders. An empty item finds that out,
    /// before everything has been sent for nothing; the answer holds for the folders inside, too.
    func canRename(beside target: URL, isFolder: Bool) throws -> Bool {
        let folder = target.deletingLastPathComponent(), server = Self.server(of: target, isFolder: isFolder)
        let known = Self.renames.withLock { known -> Bool? in
            if let answer = known[server + folder.path] { return answer }
            var above = folder.path
            while above != "/", !above.isEmpty {
                above = (above as NSString).deletingLastPathComponent
                if known[server + above] == true { return true }
            }
            return nil
        }
        if let known { return known }
        if Self.readKept(dropBoxes).contains(server + folder.path) { return false }
        let first = name(beside: target), second = name(beside: target)
        do {
            let client = try connect(first)
            if isFolder { try client.makeDirectory(first.path) } else { try client.createEmptyFile(first.path) }
        } catch {
            guard RemoteTree.isOfOneItem(error) else { throw error }
            _ = remove(first)
            settled(second)
            return false
        }
        let works: Bool
        do { try connect(first).rename(first.path, to: second.path); works = true } catch {
            guard RemoteTree.isOfOneItem(error) else { throw error }
            works = false
        }
        settled(works ? first : second)
        if !remove(works ? second : first), !works {
            // A folder that takes uploads and gives nothing back. The empty item stays there, so this is
            // remembered for good: one is enough.
            tryLeft = first
            settled(first)
            try? FileManager.default.createDirectory(at: dropBoxes.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(Self.readKept(dropBoxes) + [server + folder.path]).write(to: dropBoxes, options: .atomic)
        }
        Self.renames.withLock { $0[server + folder.path] = works }
        return works
    }

    /// The empty item of the last `canRename`, when the server would not remove it. Handed out once.
    func takeTryLeft() -> URL? { defer { tryLeft = nil }; return tryLeft }

    private static func readKept(_ file: URL) -> [String] { (try? JSONDecoder().decode([String].self, from: Data(contentsOf: file))) ?? [] }

    // MARK: After a crash

    private static func write(_ entries: [Entry], to note: URL) {
        guard !entries.isEmpty else { try? FileManager.default.removeItem(at: note); return }
        try? FileManager.default.createDirectory(at: note.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(entries).write(to: note, options: .atomic)
    }

    private static func read(_ note: URL) -> [Entry] {
        (try? JSONDecoder().decode([Entry].self, from: Data(contentsOf: note))) ?? []
    }

    /// The notes that wait for their server, by its session key.
    private static let waiting = OSAllocatedUnfairLock(initialState: [String: [URL]]())

    static func wait(for notes: [URL]) {
        for note in notes {
            guard let url = read(note).first.flatMap({ URL(string: $0.hidden) }), let key = RemoteTarget(url)?.key else { continue }
            waiting.withLock { $0[key, default: []].append(note) }
        }
    }

    /// The notes for the server of `url`, each handed out once.
    static func take(for url: URL) -> [URL] {
        guard waiting.withLock({ !$0.isEmpty }), let key = RemoteTarget(url)?.key else { return [] }
        return waiting.withLock { $0.removeValue(forKey: key) ?? [] }
    }

    /// Removes what the jobs of these notes left on the server, and puts an old item that was set aside back
    /// when nothing took its place. What cannot be done now stays noted for the next start, for 90 days.
    static func clean(_ notes: [URL], on client: RemoteClient) {
        for note in notes {
            let age = ((try? FileManager.default.attributesOfItem(atPath: note.path))?[.modificationDate] as? Date).map { Date().timeIntervalSince($0) } ?? 0
            let all = read(note)
            let left = all.filter { entry in
                guard let hidden = URL(string: entry.hidden), isOurs(hidden.lastPathComponent, aside: entry.original != nil) else { return false }
                do {
                    guard try client.isPresent(hidden.path) else { return false }
                    if let original = entry.original.flatMap({ URL(string: $0) }), try !client.isPresent(original.path) {
                        try client.rename(hidden.path, to: original.path)
                    } else {
                        try client.removeRecursively(hidden.path)
                    }
                    return false
                } catch { return true }
            }
            if left.isEmpty || age > 90 * 86_400 { try? FileManager.default.removeItem(at: note) } else if left != all { write(left, to: note) }
        }
    }

    /// Nothing but a name that Bamboo makes is ever removed, whatever the note says.
    private static func isOurs(_ name: String, aside: Bool) -> Bool {
        name.hasPrefix(aside ? asidePrefix : partPrefix)
    }

    /// At the start, before any job.
    @MainActor static func watchServers() {
        wait(for: UnfinishedCopies.abandoned(in: notes, isRunning: UnfinishedCopies.isBamboo))
        RemoteSessions.onClient = { url, client in
            let notes = take(for: url)
            guard !notes.isEmpty else { return }
            DispatchQueue.global(qos: .utility).async { clean(notes, on: client) }
        }
    }
}
