import Foundation

/// The two calls a replace needs from a server.
protocol ReplaceStore: AnyObject {
    func removeRecursively(_ path: String) throws
    func rename(_ from: String, to: String) throws
}

/// Replace on a server that cannot swap two names cheaply (S3, phones): the new item is written
/// under a temporary name first, so a failed transfer leaves the old one alone.
enum SafeReplace {
    /// The old item is gone and the new one could not take its name: it is complete under `path`.
    struct Stranded: LocalizedError {
        let path: String
        let underlying: Error
        var errorDescription: String? {
            String(localized: "The new copy is complete, but could not be renamed (\(underlying.localizedDescription)). It was left as \(path).",
                   comment: "First %@ is an error, second a file name on a server")
        }
    }

    /// Writes the new item with `write` under `temporary`, then replaces `old` with it. Only
    /// when the write succeeded is the old item removed; a failed write removes what it left.
    static func replace(_ old: String, using temporary: String, on store: ReplaceStore, write: () throws -> Void) throws {
        do { try write() } catch {
            try? store.removeRecursively(temporary)
            throw error
        }
        try swapIn(temporary, for: old, on: store)
    }

    /// The last step, for a new item that is complete under `new`. The old one goes, then the
    /// new one takes its name. If that rename fails the new one stays where it is (`Stranded`).
    static func swapIn(_ new: String, for old: String, on store: ReplaceStore) throws {
        try store.removeRecursively(old)
        do { try store.rename(new, to: old) } catch { throw Stranded(path: new, underlying: error) }
    }
}
