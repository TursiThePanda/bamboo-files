import Foundation

/// What every walk through local folders (FolderSize, DiskTree) shares, so the two cannot drift:
/// the resource keys, what counts as a file or a folder, and which entries are left out.
enum FolderWalk {
    static let keys: [URLResourceKey] = [
        .fileSizeKey, .totalFileAllocatedSizeKey, .isRegularFileKey, .isDirectoryKey, .isVolumeKey, .linkCountKey,
    ]

    enum Kind: Equatable, Sendable {
        /// Another disk mounted inside (a server, /System/Volumes/Data under /): not part of the folder.
        case volume
        case directory
        case file(bytes: Int64, allocated: Int64, links: Int)
        /// Symbolic links (never followed), sockets, entries that cannot be read.
        case other
    }

    static func kind(of url: URL) -> Kind {
        guard let v = try? url.resourceValues(forKeys: Set(keys)) else { return .other }
        if v.isVolume == true { return .volume }
        if v.isDirectory == true { return .directory }
        if v.isRegularFile == true {
            return .file(bytes: Int64(v.fileSize ?? 0), allocated: Int64(v.totalFileAllocatedSize ?? 0), links: v.linkCount ?? 1)
        }
        return .other
    }
}
