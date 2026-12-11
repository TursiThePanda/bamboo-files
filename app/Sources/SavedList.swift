import Foundation

/// Lists the person built up (saved servers, favourites, tags) kept in UserDefaults as JSON.
///
/// Loading used to be all or nothing: one entry that did not decode made the whole list load as
/// empty, and the next change saved that empty list over the real one. Now an entry that does not
/// decode is skipped on its own, and data that cannot be read is copied to "<key>.backup" before
/// anything can save over it.
enum SavedList {
    struct Loaded<T> {
        var items: [T]
        /// Entries that did not decode and were left out.
        var skipped: Int
        /// The data is not a JSON array at all.
        var unreadable: Bool
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> Loaded<T> {
        if let all = try? JSONDecoder().decode([T].self, from: data) {
            return Loaded(items: all, skipped: 0, unreadable: false)
        }
        guard let entries = try? JSONDecoder().decode([Lossy<T>].self, from: data) else {
            return Loaded(items: [], skipped: 0, unreadable: true)
        }
        let items = entries.compactMap(\.value)
        return Loaded(items: items, skipped: entries.count - items.count, unreadable: false)
    }

    /// The saved list, or nil when nothing is saved under the key or it cannot be read at all.
    /// A list that loses entries on the way is backed up first.
    static func load<T: Decodable>(_ type: T.Type, key: String, defaults: UserDefaults = .standard) -> [T]? {
        guard let data = defaults.data(forKey: key) else { return nil }
        let loaded = decode(type, from: data)
        if loaded.unreadable || loaded.skipped > 0 {
            let backup = key + ".backup"
            // The first copy is kept: a later failure must not replace it with a shorter list.
            if defaults.data(forKey: backup) == nil { defaults.set(data, forKey: backup) }
            NSLog("Bamboo: saved list \(key) could not be read completely (\(loaded.unreadable ? "unreadable" : "\(loaded.skipped) entries skipped")); original kept as \(backup)")
        }
        return loaded.unreadable ? nil : loaded.items
    }

    /// Writes one instance's list without overwriting what another instance saved meanwhile.
    ///
    /// Saving used to write the whole in-memory list: an instance with an old or empty list wiped
    /// the changes of another, and after unreadable data the first change saved over it. Now each
    /// save reads the stored list again and applies only what this instance changed since it last
    /// loaded or saved (added, changed, removed entries by id), and a stored list that cannot be
    /// read is never written over unless the person agrees.
    final class Writer<T: Codable & Identifiable & Equatable> where T.ID: Hashable {
        let key: String
        private let defaults: UserDefaults
        /// What this instance last loaded or wrote: the baseline its changes are measured against.
        private var base: [T]
        /// The stored data cannot be read: nothing is written until the person says to start over.
        private(set) var blocked: Bool
        /// Asked once when a save is blocked; true means "start a new list". Nil: never.
        private let askStartOver: (() -> Bool)?
        private var asked = false

        init(key: String, base: [T], defaults: UserDefaults = .standard, askStartOver: (() -> Bool)? = nil) {
            self.key = key
            self.base = base
            self.defaults = defaults
            self.askStartOver = askStartOver
            blocked = defaults.data(forKey: key).map { SavedList.decode(T.self, from: $0).unreadable } ?? false
        }

        func save(_ items: [T]) {
            var stored: [T] = []
            if let data = defaults.data(forKey: key) {
                let loaded = SavedList.decode(T.self, from: data)
                if loaded.unreadable {
                    blocked = true
                    if defaults.data(forKey: key + ".backup") == nil { defaults.set(data, forKey: key + ".backup") }
                } else {
                    blocked = false
                    stored = loaded.items
                }
            } else {
                blocked = false
            }
            if blocked {
                if !asked, let askStartOver {
                    asked = true
                    if askStartOver() { blocked = false; stored = [] }
                }
                if blocked {
                    NSLog("Bamboo: not saving \(key): the stored list cannot be read; original kept as \(key).backup")
                    return
                }
            }
            let merged = SavedList.merge(stored: stored, base: base, new: items)
            if let data = try? JSONEncoder().encode(merged) { defaults.set(data, forKey: key) }
            base = items
        }
    }

    /// `stored` with this instance's changes from `base` to `new` applied; entries only others
    /// know about stay as they are.
    static func merge<T: Identifiable & Equatable>(stored: [T], base: [T], new: [T]) -> [T] where T.ID: Hashable {
        let baseByID = Dictionary(base.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let newIDs = Set(new.map(\.id))
        let removed = Set(base.map(\.id)).subtracting(newIDs)
        var result = stored.filter { !removed.contains($0.id) }
        for item in new {
            if let i = result.firstIndex(where: { $0.id == item.id }) {
                if let old = baseByID[item.id], old != item { result[i] = item }
            } else if baseByID[item.id] != item {
                // New here, or changed here after another instance deleted it: it stays.
                result.append(item)
            }
        }
        // This instance moved entries: its order wins for the entries it has, others' go last.
        let order = new.map(\.id)
        let baseOrder = base.map(\.id).filter { newIDs.contains($0) }
        if order.filter({ baseOrder.contains($0) }) != baseOrder {
            let position = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            result = result.enumerated().sorted {
                let a = position[$0.element.id] ?? Int.max, b = position[$1.element.id] ?? Int.max
                return a != b ? a < b : $0.offset < $1.offset
            }.map(\.element)
        }
        return result
    }

    /// One array entry; nil when it does not decode, so the entries around it still load.
    private struct Lossy<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }
}
