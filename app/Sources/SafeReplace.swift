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

    /// The old file was being written over when it failed. The new one is complete under `path`.
    struct HalfWritten: LocalizedError {
        let path: String
        let underlying: Error
        var errorDescription: String? {
            String(localized: "The file on the server may be incomplete now (\(underlying.localizedDescription)). Your version is complete beside it, as \(path).",
                   comment: "First %@ is an error, second a file name on a server")
        }
    }

    /// For a file that must stay the same item (another account owns it, or its name is a link):
    /// `write` puts the new content into it. `temporary` already holds the whole new version, so a
    /// failure in the middle loses nothing; it goes when the file is written.
    static func writeInto(using temporary: String, on store: ReplaceStore, write: () throws -> Void) throws {
        do { try write() } catch { throw HalfWritten(path: temporary, underlying: error) }
        try? store.removeRecursively(temporary)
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
