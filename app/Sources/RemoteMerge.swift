import Foundation
import UniformTypeIdentifiers

/// What the folder merge needs of a place that holds items: this Mac, or a server (SFTP, FTP,
/// S3, a phone). Kept small so the merge rules run, and are tested, against a fake place.
protocol MergeStore: AnyObject {
    /// The names in a folder; throws when it cannot be listed.
    func names(_ folder: URL) throws -> [String]
    /// Throws when it cannot be found out.
    func exists(_ url: URL) throws -> Bool
    /// A real folder (a link to one is not) that is not a package (.app, .pages, ...), which is one thing.
    func isMergeableFolder(_ url: URL) -> Bool
    /// The size of a file, when the place says.
    func size(_ url: URL) -> Int64?
    /// Removes the folder only when nothing at all is in it (not even a name that is left out of `names`).
    func removeIfEmpty(_ folder: URL)
}

/// The merge walk of `FolderMerge` for sources and destinations on servers or phones. How one
/// item is transferred is up to the job (`copy`, `replace`); what is decided here is the rest:
/// what counts as arrived, and that a move takes an item from its source only then.
enum RemoteMerge {
    /// How an item got to its new place.
    enum Sent {
        /// Renamed on the same server: it is not in the source any more.
        case moved
        /// Copied. `takeAway` removes from the source what arrived, and throws when something stayed.
        case copied(takeAway: () throws -> Void)
    }

    struct Move {
        /// Puts a copy of `src` at `dst`, which does not exist.
        var copy: (_ src: URL, _ dst: URL) throws -> Sent
        /// Puts `src` in place of `dst`, which exists (the old one goes when the new one is complete).
        var replace: (_ src: URL, _ dst: URL) throws -> Sent
    }

    struct Arrival: LocalizedError {
        let name: String
        var errorDescription: String? {
            String(localized: "“\(name)” did not arrive complete, so the original was left where it is.", comment: "%@ is a file name")
        }
    }

    /// `store` gives the place an address lives in. `decide`, `unique`, `left` and `isCancelled`
    /// are the job's.
    static func hooks(move: Bool, store: @escaping (URL) -> MergeStore, transfer: Move,
                      isCancelled: @escaping () -> Bool,
                      decide: @escaping (_ src: URL, _ dst: URL) -> FolderMerge.Decision,
                      unique: @escaping (URL) throws -> URL,
                      left: @escaping (URL) -> Void) -> FolderMerge.Hooks {
        /// The item is at `dst`, and (a file, when both places give a size) whole. Only then may a move take it from `src`.
        func finish(_ src: URL, _ dst: URL, _ sent: Sent) throws {
            guard try store(dst).exists(dst) else { throw Arrival(name: src.lastPathComponent) }
            guard case .copied(let takeAway) = sent else { return }
            if let a = store(src).size(src), let b = store(dst).size(dst), a != b { throw Arrival(name: src.lastPathComponent) }
            if move { try takeAway() }
        }
        return FolderMerge.Hooks(
            isCancelled: isCancelled,
            isMergeable: { store($0).isMergeableFolder($0) },
            decide: decide,
            transfer: { s, d in try finish(s, d, try transfer.copy(s, d)) },
            replace: { s, d in try finish(s, d, try transfer.replace(s, d)) },
            unique: unique,
            same: { $0.absoluteString == $1.absoluteString },
            placed: { _, _ in },
            left: left,
            list: { try store($0).names($0) },
            exists: { try store($0).exists($0) },
            // Only a folder with nothing in it: what was skipped, failed or not listed stays.
            removeEmpty: { store($0).removeIfEmpty($0) })
    }

    /// Whether a name on a server is a package (.app, .pages, ...): moved as one thing, not merged.
    static func isPackageName(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension
        return !ext.isEmpty && UTType(filenameExtension: ext)?.conforms(to: .package) == true
    }
}

/// This Mac.
final class LocalMergeStore: MergeStore {
    func names(_ folder: URL) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path) }
    func exists(_ url: URL) -> Bool { FolderMerge.localExists(url) }
    func isMergeableFolder(_ url: URL) -> Bool { FolderMerge.isMergeableFolder(url) }
    func size(_ url: URL) -> Int64? { (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init) }
    func removeIfEmpty(_ folder: URL) {
        guard ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? ["?"]).isEmpty else { return }
        try? FileManager.default.removeItem(at: folder)
    }
}
