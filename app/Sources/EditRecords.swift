import Foundation

/// A server file that was opened in another app, as it is remembered between two runs of Bamboo
/// (#61): without it an edit that had not reached the server was taken for an old copy at the next
/// start and downloaded over.
struct EditRecord: Codable, Equatable, Sendable {
    /// The path of Bamboo's local copy.
    var local: String
    /// The address on the server, without a password.
    var remote: String
    /// The local copy's date and size when it last matched the server.
    var date: Date
    var size: Int
    /// The server file's date at that time; nil if the server gives none.
    var serverModified: Date?
    /// An upload failed, was refused by the person or was running when Bamboo quit.
    var unsent: Bool
    var opened: Date
}

enum EditRecords {
    static let key = "openedServerFiles"
    /// More than anyone has open; the oldest go first, but never one with changes.
    static let most = 500
    /// A copy opened longer ago is looked at when it is opened again, not every second.
    static let watchFor: TimeInterval = 7 * 86_400

    enum State: Equatable {
        /// The local copy is gone: nothing to remember.
        case gone
        /// As it was when it last matched the server.
        case clean
        /// Changed since, and the server does not have the change.
        case changed
    }

    /// `now`: the copy's date and size, nil when there is no file.
    static func state(_ record: EditRecord, now: (date: Date, size: Int)?) -> State {
        guard let now else { return .gone }
        // Dates from JSON and from the disk may differ in the last bits.
        let same = abs(now.date.timeIntervalSince(record.date)) < 0.001 && now.size == record.size
        return same && !record.unsent ? .clean : .changed
    }

    static func load(_ defaults: UserDefaults = .standard) -> [EditRecord] {
        SavedList.load(EditRecord.self, key: key, defaults: defaults) ?? []
    }

    static func save(_ records: [EditRecord], _ defaults: UserDefaults = .standard) {
        var kept = records
        if kept.count > most {
            let recent = Set(records.filter { !$0.unsent }.sorted { $0.opened > $1.opened }.prefix(most).map(\.local))
            kept = records.filter { $0.unsent || recent.contains($0.local) }
        }
        if let data = try? JSONEncoder().encode(kept.sorted { $0.local < $1.local }) { defaults.set(data, forKey: key) }
    }
}
