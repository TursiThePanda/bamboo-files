import Foundation

/// Where the items Bamboo Files put in the Trash came from (#23). macOS keeps that place in a file only
/// Finder can read, so this list holds Bamboo's own items; what another app put in the Trash is not in it.
/// An entry counts only while the very same file (its number on the disk) lies under that name.
final class PutBack: @unchecked Sendable {
    struct Entry: Codable, Equatable {
        let trashed: String
        let origin: String
        let file: UInt64
    }

    enum Failure: Error { case unknown, taken, folderMissing, other(Int32) }

    static let shared = PutBack(file: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(AppIdentity.id).appendingPathComponent("Trashed Items.json"))

    private static let most = 5000
    private let file: URL
    private let lock = NSLock()
    private let writing = DispatchQueue(label: "put-back", qos: .utility)
    private var entries: [String: Entry]
    /// The paths in the order they were trashed, for dropping the oldest.
    private var order: [String]

    init(file: URL) {
        self.file = file
        let saved = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
        entries = Dictionary(saved.map { ($0.trashed, $0) }, uniquingKeysWith: { _, new in new })
        order = saved.map(\.trashed)
    }

    private static func number(_ path: String) -> UInt64? {
        var info = stat()
        return lstat(path, &info) == 0 ? UInt64(info.st_ino) : nil
    }

    func remember(_ items: [(from: URL, trashed: URL)]) {
        let new = items.compactMap { item in
            Self.number(item.trashed.path).map { Entry(trashed: item.trashed.path, origin: item.from.path, file: $0) }
        }
        guard !new.isEmpty else { return }
        let again = Set(new.map(\.trashed))
        lock.withLock {
            order.removeAll { again.contains($0) }
            for entry in new { entries[entry.trashed] = entry; order.append(entry.trashed) }
            for old in order.prefix(max(0, order.count - Self.most)) { entries[old] = nil }
            order = Array(order.suffix(Self.most))
        }
        save()
    }

    /// Items deleted from the Trash for good: their old places are forgotten with them.
    func forget(_ urls: [URL]) {
        let gone = Set(urls.map(\.path))
        let changed = lock.withLock {
            let before = order.count
            order.removeAll { gone.contains($0) }
            for path in gone { entries[path] = nil }
            return order.count != before
        }
        if changed { save() }
    }

    /// Asked while a menu is drawn: from memory only.
    func knows(_ url: URL) -> Bool { lock.withLock { entries[url.path] != nil } }

    /// Moves the item back. Never over something that has its name now. Returns where it went.
    func restore(_ url: URL) -> Result<URL, Failure> {
        guard let entry = lock.withLock({ entries[url.path] }), Self.number(url.path) == entry.file else { return .failure(.unknown) }
        let origin = URL(fileURLWithPath: entry.origin)
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: origin.deletingLastPathComponent().path, isDirectory: &isFolder), isFolder.boolValue else {
            return .failure(.folderMissing)
        }
        guard Self.number(origin.path) == nil else { return .failure(.taken) }
        if renamex_np(url.path, origin.path, UInt32(RENAME_EXCL)) == 0 { return .success(origin) }
        switch errno {
        case EEXIST: return .failure(.taken)
        case ENOTSUP, EXDEV, EINVAL:
            // A disk without that kind of rename: moveItem refuses a taken name too.
            do { try FileManager.default.moveItem(at: url, to: origin); return .success(origin) } catch {
                return .failure(Self.number(origin.path) == nil ? .other(EIO) : .taken)
            }
        case let code: return .failure(.other(code))
        }
    }

    private func save() {
        writing.async { [self] in
            let list = lock.withLock { order.compactMap { entries[$0] } }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(list) { try? data.write(to: file, options: .atomic) }
        }
    }

    /// For the tests: waits until the list is written.
    func finishSaving() { writing.sync {} }
}
