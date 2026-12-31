import Foundation

/// What an item on this Mac looked like right before its copy to another disk began. The end of the move
/// takes away only what still looks the same: a file that another app added or changed while the copy ran
/// was not copied, or not in this form, and the original is the only one there is (#115).
struct SourceRecord {
    private struct Stamp: Equatable {
        let kind: mode_t
        var size: Int64 = 0, seconds = 0, nanoseconds = 0
    }

    private var stamps: [String: Stamp] = [:]
    private let dates: Bool

    /// `dates`: compare modification dates too. Not on a phone, whose file system makes some of them up.
    init(_ src: URL, dates: Bool = true) {
        self.dates = dates
        note(src.path)
    }

    private mutating func note(_ item: String) {
        guard let stamp = stamp(item) else { return }
        stamps[item] = stamp
        guard stamp.kind == S_IFDIR else { return }
        for name in Self.names(in: item) ?? [] { note(item + "/" + name) }
    }

    /// Everything in a folder, as the disk has it. FileManager leaves the "._" files out of its lists, but the copy
    /// brings them along, and a folder with one in it cannot be removed. Nil: it could not be read to the end.
    private static func names(in folder: String) -> [String]? {
        guard let stream = opendir(folder) else { return nil }
        defer { closedir(stream) }
        var names: [String] = []
        while true {
            errno = 0
            guard let entry = readdir(stream) else { return errno == 0 ? names : nil }
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) }
            }
            if name != ".", name != ".." { names.append(name) }
        }
    }

    private static func isThere(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }

    private func stamp(_ item: String) -> Stamp? {
        var info = stat()
        guard lstat(item, &info) == 0 else { return nil }
        let kind = info.st_mode & S_IFMT
        // The date of a folder changes with every item that is taken out of it.
        guard kind != S_IFDIR else { return Stamp(kind: kind) }
        return Stamp(kind: kind, size: Int64(info.st_size), seconds: dates ? info.st_mtimespec.tv_sec : 0,
                     nanoseconds: dates ? info.st_mtimespec.tv_nsec : 0)
    }

    /// The copy at the destination is whole, but these items came or changed while it was made.
    struct Changed: LocalizedError {
        let names: String
        var errorDescription: String? {
            String(localized: "Some items were added or changed while the copy ran, so they were left in the original folder: \(names)", comment: "After a move to another disk; %@ is a list of file names")
        }
    }

    private struct Outcome {
        /// Did not arrive.
        var left: [String] = []
        var links: [String] = []
        var changed: [String] = []
        /// The first item that could not be removed, and why.
        var failure: Error?
        var full: String?
    }

    /// The end of a move whose copy lies whole at `target`. Every item is looked at again right before it goes.
    /// `linksLeftOut`: the copy left links inside the folder out (a phone), so they stay.
    /// Throws when something is still in the source.
    func takeAway(_ src: URL, arrivedAt target: URL, linksLeftOut: Bool = false) throws {
        var outcome = Outcome()
        remove(src.path, target.path, linksLeftOut, &outcome)
        if !outcome.left.isEmpty || !outcome.links.isEmpty {
            throw SourceItems.Stayed(names: SourceItems.names(outcome.left + outcome.links + outcome.changed))
        }
        if !outcome.changed.isEmpty { throw Changed(names: SourceItems.names(outcome.changed)) }
        if let failure = outcome.failure { throw failure }
        if let full = outcome.full { throw SourceItems.NotEmptied(folder: full) }
    }

    /// True when the item is gone.
    @discardableResult
    private func remove(_ item: String, _ target: String, _ linksLeftOut: Bool, _ outcome: inout Outcome) -> Bool {
        guard let now = stamp(item) else { return true }
        let name = (item as NSString).lastPathComponent
        // Finder writes these whenever it likes, and they hold nothing but the look of the folder.
        let isLook = name == ".DS_Store" && now.kind == S_IFREG
        if !isLook {
            guard stamps[item] == now else { outcome.changed.append(item); return false }
            if linksLeftOut, now.kind == S_IFLNK { outcome.links.append(item); return false }
            guard Self.isThere(target) else { outcome.left.append(item); return false }
        }
        guard now.kind == S_IFDIR else { return done(unlink(item), item, &outcome) }

        guard let names = Self.names(in: item) else {
            outcome.left.append(item)
            return false
        }
        var gone = true
        var stayed: Set<String> = []
        // "._name" holds the attributes of "name" on a disk that has no place for them. The system removes
        // the two as one there, so it is looked at after the item it belongs to.
        for inner in names.filter({ !$0.hasPrefix("._") }).sorted() + names.filter({ $0.hasPrefix("._") }).sorted() {
            let child = item + "/" + inner, there = target + "/" + inner
            if inner.hasPrefix("._"), stayed.contains(String(inner.dropFirst(2))), !Self.isThere(there) { continue }
            if !remove(child, there, linksLeftOut, &outcome) { gone = false; stayed.insert(inner) }
        }
        guard gone else { return false }
        if rmdir(item) == 0 { return true }
        // Something new came in the very last moment, or the system lists less than there is.
        if errno == ENOTEMPTY || errno == EEXIST { if outcome.full == nil { outcome.full = name }; return false }
        return done(-1, item, &outcome)
    }

    private func done(_ result: Int32, _ item: String, _ outcome: inout Outcome) -> Bool {
        let code = errno
        if result == 0 || code == ENOENT { return true }
        if outcome.failure == nil {
            let reason = NSError(domain: NSPOSIXErrorDomain, code: Int(code)).localizedDescription
            outcome.failure = NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSLocalizedDescriptionKey: "\((item as NSString).lastPathComponent): \(reason)"])
        }
        return false
    }
}
