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

    /// One array entry; nil when it does not decode, so the entries around it still load.
    private struct Lossy<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) throws { value = try? T(from: decoder) }
    }
}
