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
    /// Returns the names of items that could not be marked.
    @discardableResult
    static func copy(from source: URL, to url: URL) -> [String] {
        guard let value = get(source) else { return [] }
        return set(value, on: url)
    }

    /// Takes the mark off Bamboo's own bundle. Bamboo is not signed with a Developer ID, so on a
    /// copy downloaded in a browser or installed by Homebrew, Gatekeeper kills Sparkle's ad-hoc
    /// signed Autoupdate helper when an update starts ("An error occurred while running the
    /// updater"). The user has already allowed the app with Open Anyway, or it would not be
    /// running. Only for an installed copy: a translocated copy is read-only, and a copy on a
    /// disk image or in Downloads is not the one that gets updated.
    static func clearOwnBundle() {
        guard PhoneService.isInstalledCopy else { return }
        let bundle = Bundle.main.bundleURL
        guard get(bundle) != nil else { return }
        removexattr(bundle.path, name, XATTR_NOFOLLOW)
        guard let walk = FileManager.default.enumerator(at: bundle, includingPropertiesForKeys: nil) else { return }
        for case let child as URL in walk {
            removexattr(child.path, name, XATTR_NOFOLLOW)
        }
    }

    static func get(_ url: URL) -> String? {
        let size = getxattr(url.path, name, nil, 0, 0, XATTR_NOFOLLOW)
        guard size > 0 else { return nil }
        var data = [UInt8](repeating: 0, count: size)
        guard getxattr(url.path, name, &data, size, 0, XATTR_NOFOLLOW) == size else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    @discardableResult
    private static func set(_ value: String, on url: URL, recursive: Bool = true) -> [String] {
        let bytes = Array(value.utf8)
        var failed: [String] = []
        if !set(bytes, on: url.path) { failed.append(url.lastPathComponent) }
        guard recursive else { return failed }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue,
              let walk = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil) else { return failed }
        for case let child as URL in walk where !set(bytes, on: child.path) { failed.append(child.lastPathComponent) }
        return failed
    }

    /// Marks one item. A read-only or locked one refuses, also its owner: it is made writable for the moment
    /// of the mark, or an app stored read-only in an archive came out without it, and Gatekeeper never looked
    /// at it (#114). True as well where the disk keeps no marks at all.
    private static func set(_ bytes: [UInt8], on path: String) -> Bool {
        func attempt() -> Int32 { setxattr(path, name, bytes, bytes.count, 0, XATTR_NOFOLLOW) == 0 ? 0 : errno }
        var code = attempt()
        if code == EACCES || code == EPERM {
            var info = stat()
            guard lstat(path, &info) == 0 else { return false }
            let locks = info.st_flags & UInt32(UF_IMMUTABLE | UF_APPEND), isLink = info.st_mode & S_IFMT == S_IFLNK
            if locks != 0 { lchflags(path, info.st_flags & ~locks) }
            if !isLink { chmod(path, info.st_mode & 0o7777 | 0o200) }
            code = attempt()
            if !isLink { chmod(path, info.st_mode & 0o7777) }
            if locks != 0 { lchflags(path, info.st_flags) }
        }
        // A link is not opened itself: what it points to has a mark of its own.
        var info = stat()
        return code == 0 || code == ENOTSUP || (lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFLNK)
    }
}
