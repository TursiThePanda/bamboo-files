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
    /// `old`: where the old one is, if it was set aside and could not come back.
    struct Stranded: LocalizedError {
        let path: String
        var old: String?
        let underlying: Error
        var errorDescription: String? {
            if let old {
                return String(localized: "The replacement could not be finished (\(underlying.localizedDescription)). The new version is complete as \(path). If the old one is missing, it is \(old).",
                              comment: "First %@ is an error, the other two are paths on a server")
            }
            return String(localized: "The new copy is complete, but could not be renamed (\(underlying.localizedDescription)). It was left as \(path).",
                   comment: "First %@ is an error, second a file name on a server")
        }
    }

    /// The old file was being written over when it failed. The new one is complete under `path`.
    /// Without a path it is complete on this Mac only.
    struct HalfWritten: LocalizedError {
        let path: String?
        let underlying: Error
        var errorDescription: String? {
            guard let path else {
                return String(localized: "The file on the server may be incomplete now (\(underlying.localizedDescription)). Your version is complete on this Mac.",
                              comment: "%@ is an error")
            }
            return String(localized: "The file on the server may be incomplete now (\(underlying.localizedDescription)). Your version is complete beside it, as \(path).",
                   comment: "First %@ is an error, second a file name on a server")
        }
    }

    /// A move on one server stopped between the two places. Nothing was removed.
    struct Divided: LocalizedError {
        let from: String
        let to: String
        let underlying: Error
        /// All of it is at `to`; only some of the originals could not be deleted (S3).
        var whole = false
        var errorDescription: String? {
            if whole {
                return String(localized: "Everything was copied, but the original could not be removed completely. \(underlying.localizedDescription)", comment: "After a move to another disk; %@ is the reason, a sentence of its own")
            }
            return String(localized: "The move did not finish (\(underlying.localizedDescription)). A part may be in \(to), the rest is in \(from). Nothing was deleted.",
                   comment: "First %@ is an error, the other two are paths on a server")
        }
    }

    /// For a file that must stay the same item (another account owns it, or its name is a link):
    /// `write` puts the new content into it. `temporary` already holds the whole new version, so a
    /// failure in the middle loses nothing; it goes when the file is written. Nil: the folder takes
    /// no new files. `unchanged` tells after a failure whether the old file is as it was (it could
    /// not even be opened): then this is an ordinary error.
    static func writeInto(using temporary: String?, unchanged: () -> Bool = { false }, on store: ReplaceStore, write: () throws -> Void) throws {
        do { try write() } catch {
            if unchanged() { throw error }
            throw HalfWritten(path: temporary, underlying: error)
        }
        if let temporary { try? store.removeRecursively(temporary) }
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
    /// new one takes its name. If that rename fails the new one stays where it is (`Stranded`). So it does
    /// when the old one was removed only in part. `oldIsWhole` tells that nothing of it went.
    static func swapIn(_ new: String, for old: String, on store: ReplaceStore, oldIsWhole: () -> Bool = { false }) throws {
        do { try store.removeRecursively(old) } catch {
            if oldIsWhole() { throw error }
            throw Stranded(path: new, underlying: error)
        }
        do { try store.rename(new, to: old) } catch { throw Stranded(path: new, underlying: error) }
    }
}
