import Foundation

/// Checks for what comes from a server or from another app, in one place
/// (security audit 2026-12-05, see DESIGN.md "Security").
enum RemoteName {
    /// A file name a server may give us. A server controls its listings: a name with a slash or
    /// a ".." would walk out of the folder Bamboo downloads into ("../../.zshrc").
    static func isSafe(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0")
    }
}

extension URL {
    /// True when this file URL lies inside `folder` (after resolving "." and "..").
    func isInside(_ folder: URL) -> Bool {
        let path = standardizedFileURL.path
        let root = folder.standardizedFileURL.path
        return path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }
}

/// Gatekeeper's mark for downloaded files. Safari sets it on everything it downloads; without it a
/// script or app from a server opens with no warning at all.
enum Quarantine {
    private static let name = "com.apple.quarantine"

    /// Marks a file as downloaded by Bamboo; a folder with everything in it unless `recursive` is false.
    static func mark(_ url: URL, recursive: Bool = true) {
        // 0083: downloaded, user-approved launch not yet given; the format Safari writes.
        let value = String(format: "0083;%08x;Bamboo Files;%@", Int(Date().timeIntervalSince1970), UUID().uuidString)
        set(value, on: url, recursive: recursive)
    }

    /// Gives everything under `url` the quarantine of `source` (an archive being extracted), if it has one.
    static func copy(from source: URL, to url: URL) {
        guard let value = get(source) else { return }
        set(value, on: url)
    }

    static func get(_ url: URL) -> String? {
        let size = getxattr(url.path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard size > 0 else { return nil }
        var data = [UInt8](repeating: 0, count: size)
        guard getxattr(url.path, name, &data, size, 0, XATTR_NOFOLLOW) == size else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    private static func set(_ value: String, on url: URL, recursive: Bool = true) {
        let bytes = Array(value.utf8)
        setxattr(url.path, name, bytes, bytes.count, 0, XATTR_NOFOLLOW)
        guard recursive else { return }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue,
              let walk = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil) else { return }
        for case let child as URL in walk {
            setxattr(child.path, name, bytes, bytes.count, 0, XATTR_NOFOLLOW)
        }
    }
}
