import Foundation

extension URL {
    /// The path written one way: "." and ".." taken out, doubled "/" made one, /tmp for /private/tmp (and the
    /// same for /var and /etc), worked out from the text alone.
    ///
    /// `standardizedFileURL` gives the same, but it asks the disk, and so do `URL(fileURLWithPath:)` and
    /// `appendingPathComponent` without `isDirectory`. A share that has stopped answering holds such a call for
    /// as long as it stays silent, so nothing that runs while the window is drawn may use them on a path that
    /// can be on a share (#101). Tests/PlainPath compares the two on real paths.
    var plainPath: String {
        guard isFileURL else { return path }
        var parts: [Substring] = []
        for part in path.split(separator: "/", omittingEmptySubsequences: true) where part != "." {
            if part == ".." { _ = parts.popLast() } else { parts.append(part) }
        }
        if parts.count > 1, parts[0] == "private", ["tmp", "var", "etc"].contains(parts[1]) { parts.removeFirst() }
        return "/" + parts.joined(separator: "/")
    }

    /// The address at `plainPath`, a folder when this one says it is one: what `standardizedFileURL` gives.
    var plainURL: URL { URL(fileURLWithPath: plainPath, isDirectory: hasDirectoryPath) }
}
