import Foundation

/// What the copy conflict dialog knows about one of the two items. A server gives only what its
/// listing returns, so every number may be missing.
struct ConflictSide: Equatable {
    var url: URL
    var isDirectory = false
    var size: Int64?
    var modified: Date?
    /// Folders: how many items are inside, all levels.
    var itemCount: Int?
    /// The walk stopped at a limit (or was cancelled): size and count are what was seen so far.
    var partial = false

    /// A folder's walk stops after this many items or seconds, so a huge tree does not hold the dialog back.
    static let walkItemLimit = 20_000
    static let walkTimeLimit: TimeInterval = 2

    /// The item on a local disk. A folder's size and count walk the folder, so call this off the
    /// main thread. `isCancelled` stops the walk (the job was cancelled).
    static func local(_ url: URL, itemLimit: Int = walkItemLimit, timeLimit: TimeInterval = walkTimeLimit,
                      isCancelled: () -> Bool = { false }) -> ConflictSide {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        let v = try? url.resourceValues(forKeys: keys)
        var side = ConflictSide(url: url, isDirectory: v?.isDirectory == true,
                                size: v?.fileSize.map(Int64.init), modified: v?.contentModificationDate)
        guard side.isDirectory else { return side }
        var total: Int64 = 0
        var count = 0
        let start = Date()
        if let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let child as URL in e {
                if count >= itemLimit || isCancelled() || (count % 64 == 0 && Date().timeIntervalSince(start) > timeLimit) {
                    side.partial = true
                    break
                }
                count += 1
                total += Int64((try? child.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            }
        }
        side.size = total
        side.itemCount = count
        return side
    }
}

/// Which of two items is newer and which is larger.
struct ConflictVerdict: Equatable {
    enum Winner: Equatable { case incoming, existing }
    var newer: Winner?
    var larger: Winner?
    var sameDate = false
    var sameSize = false

    /// Servers and FAT keep whole seconds or even two-second steps: closer than this is the same time.
    static let dateTolerance: TimeInterval = 2

    init(incoming: ConflictSide, existing: ConflictSide) {
        if let a = incoming.modified, let b = existing.modified {
            if abs(a.timeIntervalSince(b)) <= Self.dateTolerance { sameDate = true }
            else { newer = a > b ? .incoming : .existing }
        }
        if let a = incoming.size, let b = existing.size {
            if a == b { sameSize = true } else { larger = a > b ? .incoming : .existing }
        }
    }
}
