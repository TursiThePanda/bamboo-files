import AppKit

/// Renaming many items at once, when they may take each other's names (a→b, b→c, or a↔b), and what a quit
/// or a crash in the middle leaves (#104).
enum BatchMove {
    struct Pair: Sendable { let from: URL; let to: URL }
    struct Result: Sendable {
        /// Which pairs got the name asked for.
        var done: [Int] = []
        /// Items that could take neither their new name nor their old one, and where they are.
        var elsewhere: [(index: Int, url: URL)] = []
    }

    /// Items are renamed in the order in which names come free, so a shift (f1→f2, f2→f3) needs no temporary
    /// name at all. Only of names that go round in a circle one item steps aside, one circle at a time: there is
    /// never more than one item under a hidden name, and it is noted where it belongs. An item whose target is
    /// taken by something outside the batch keeps its old name, or gets a free visible one when that is gone.
    /// Runs on any thread.
    static func run(_ pairs: [Pair], notes: URL = ParkedItem.notes) -> Result {
        RenameWork.shared.begin()
        defer { RenameWork.shared.end() }
        let fm = FileManager.default
        // The path as it is written: standardizing gives another text for a name that is gone than for one that
        // is there, and names go while this runs. Without case, as most disks compare names.
        let from = pairs.map { $0.from.path.lowercased() }, to = pairs.map { $0.to.path.lowercased() }
        /// How many items of the batch still have a name.
        var holders: [String: Int] = [:]
        for key in from { holders[key, default: 0] += 1 }
        /// The items waiting for a name to come free.
        var waiting: [String: [Int]] = [:]
        var ready: [Int] = [], result = Result(), settled = [Bool](repeating: false, count: pairs.count)
        for i in pairs.indices {
            // Its own old name does not count: a change of case only is one item, not two.
            if holders[to[i], default: 0] - (to[i] == from[i] ? 1 : 0) > 0 { waiting[to[i], default: []].append(i) } else { ready.append(i) }
        }
        func leaves(_ i: Int) {
            holders[from[i], default: 1] -= 1
            if holders[from[i]] == 0, let next = waiting.removeValue(forKey: from[i]) { ready.append(contentsOf: next.filter { !settled[$0] }) }
        }
        func work() {
            while let i = ready.popLast() {
                settled[i] = true
                let pair = pairs[i]
                // moveItem never writes over anything. A new name that differs only in case "exists" on most
                // disks, as the item itself.
                if !exists(pair.to) || isSame(pair.from, pair.to), (try? fm.moveItem(at: pair.from, to: pair.to)) != nil { result.done.append(i) }
                // Also when it stayed: whoever wants its name finds it taken then, and keeps its own.
                leaves(i)
            }
        }
        work()
        for i in pairs.indices where !settled[i] {
            settled[i] = true
            let pair = pairs[i]
            let temp = pair.from.deletingLastPathComponent().appendingPathComponent(".bamboo-rename-\(UUID().uuidString)")
            let note = ParkedItem(temp, belongsAt: pair.from, notes: notes)
            guard (try? fm.moveItem(at: pair.from, to: temp)) != nil else { note.settled(); leaves(i); work(); continue }
            leaves(i)
            work()
            if !exists(pair.to), (try? fm.moveItem(at: temp, to: pair.to)) != nil {
                result.done.append(i)
            } else if !exists(pair.from), (try? fm.moveItem(at: temp, to: pair.from)) != nil {
                // Back where it was.
            } else {
                let free = ParkedItem.freeName(beside: pair.from) { (try? fm.moveItem(at: temp, to: $0)) != nil }
                // If even that failed, the item is still under the hidden name: say where it is.
                result.elsewhere.append((i, free ?? temp))
            }
            note.settled()
        }
        return result
    }

    /// Something has this name, a link that points nowhere included.
    static func exists(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0
    }

    private static func isSame(_ a: URL, _ b: URL) -> Bool {
        var x = stat(), y = stat()
        return lstat(a.path, &x) == 0 && lstat(b.path, &y) == 0 && x.st_dev == y.st_dev && x.st_ino == y.st_ino
    }
}

/// An item that is under a hidden temporary name for a moment, with a note of where it belongs. The note is
/// written before the item steps aside and goes when it has a proper name again; one that is still there at the
/// next start tells where to put the item.
final class ParkedItem {
    static var notes: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(AppIdentity.id).appendingPathComponent("Parked Items")
    }

    private struct Note: Codable { let temporary: String; let original: String }
    private let temporary: URL
    private let note: URL

    init(_ temporary: URL, belongsAt original: URL, notes: URL = ParkedItem.notes) {
        self.temporary = temporary
        note = notes.appendingPathComponent("\(getpid())-\(UUID().uuidString.prefix(8).lowercased())")
        try? FileManager.default.createDirectory(at: notes, withIntermediateDirectories: true)
        try? JSONEncoder().encode(Note(temporary: temporary.path, original: original.path)).write(to: note, options: .atomic)
    }

    /// The note goes, unless the item is still under the temporary name.
    func settled() {
        if !BatchMove.exists(temporary) { try? FileManager.default.removeItem(at: note) }
    }

    /// "name 2.ext" ... "name 999.ext", then a name no one else can have taken: the first that `take` accepts.
    static func freeName(beside url: URL, take: (URL) -> Bool) -> URL? {
        let ext = url.pathExtension, base = url.deletingPathExtension().lastPathComponent
        for n in (2...999).map(String.init) + [String(UUID().uuidString.prefix(8))] {
            let name = url.deletingLastPathComponent().appendingPathComponent("\(base) \(n)" + (ext.isEmpty ? "" : ".\(ext)"))
            if !BatchMove.exists(name), take(name) { return name }
        }
        return nil
    }

    /// Gives the items of these notes their names back. A folder that is not there now (a disk that is not
    /// connected) keeps its note for the next start, for 90 days.
    static func restore(_ notes: [URL]) {
        let fm = FileManager.default
        for file in notes {
            guard let data = try? Data(contentsOf: file), let note = try? JSONDecoder().decode(Note.self, from: data) else { continue }
            let temporary = URL(fileURLWithPath: note.temporary), original = URL(fileURLWithPath: note.original)
            var waits = false
            if BatchMove.exists(temporary) {
                if BatchMove.exists(original) || (try? fm.moveItem(at: temporary, to: original)) == nil {
                    waits = freeName(beside: original) { (try? fm.moveItem(at: temporary, to: $0)) != nil } == nil
                }
            } else {
                waits = !BatchMove.exists(temporary.deletingLastPathComponent())
            }
            let age = ((try? fm.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date).map { Date().timeIntervalSince($0) } ?? 0
            if !waits || age > 90 * 86_400 { try? fm.removeItem(at: file) }
        }
    }

    @MainActor static func restoreAfterCrash() {
        let left = UnfinishedCopies.abandoned(in: notes) { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier == AppIdentity.id }
        guard !left.isEmpty else { return }
        Task.detached(priority: .userInitiated) { restore(left) }
    }
}

/// Renames and undo steps that are at work, which no operation in the queue shows: quitting waits for them.
/// Asked while the main queue may stand still, so it is a plain count behind a lock.
final class RenameWork: @unchecked Sendable {
    static let shared = RenameWork()
    private let lock = NSLock()
    private var count = 0
    func begin() { lock.withLock { count += 1 } }
    func end() { lock.withLock { count -= 1 } }
    var isWorking: Bool { lock.withLock { count > 0 } }
}
