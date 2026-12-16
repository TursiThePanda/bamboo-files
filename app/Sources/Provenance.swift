import Foundation

/// Where a file came from, as Finder's Get Info shows it ("Where from"): the addresses a browser
/// stored with it, and the app and time Gatekeeper's quarantine mark records. Read only.
struct DownloadOrigin: Equatable, Sendable {
    /// The file's address, then the page it was linked from (kMDItemWhereFroms).
    var sources: [String] = []
    /// The app that downloaded it (Safari, Mail, Bamboo Files...), from com.apple.quarantine.
    var app: String?
    var date: Date?

    var isEmpty: Bool { sources.isEmpty && app == nil }

    nonisolated static func read(_ url: URL) -> DownloadOrigin? {
        guard url.isFileURL else { return nil }
        var origin = DownloadOrigin()
        if let data = attribute("com.apple.metadata:kMDItemWhereFroms", of: url),
           let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String] {
            origin.sources = list.filter { !$0.isEmpty }
        }
        if let data = attribute("com.apple.quarantine", of: url) {
            (origin.app, origin.date) = parse(quarantine: String(decoding: data, as: UTF8.self))
        }
        return origin.isEmpty ? nil : origin
    }

    /// "0083;5f3a1b2c;Safari;UUID": flags, the time in hexadecimal seconds, the app, an id. Any
    /// part can be missing.
    nonisolated static func parse(quarantine value: String) -> (app: String?, date: Date?) {
        let parts = value.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
        let date = parts.count > 1 ? Int(parts[1], radix: 16).map { Date(timeIntervalSince1970: TimeInterval($0)) } : nil
        let app = parts.count > 2 && !parts[2].isEmpty ? parts[2] : nil
        return (app, date)
    }

    private nonisolated static func attribute(_ name: String, of url: URL) -> Data? {
        let size = getxattr(url.path, name, nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var data = Data(count: size)
        let read = data.withUnsafeMutableBytes { getxattr(url.path, name, $0.baseAddress, size, 0, 0) }
        return read == size ? data : nil
    }
}
