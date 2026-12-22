import Foundation

/// BAM-150: the name a tab shows for a local folder, without asking the disk while a view is drawn
/// (`FileManager.displayName(atPath:)` reads the file). The folder's own name shows at once; the
/// real display name (the disk's name for "/", a localized name) is asked on a background queue,
/// once per path, and views watching `version` draw again when it arrives.
final class LocalNames: ObservableObject, @unchecked Sendable {
    static let shared = LocalNames()
    @Published private(set) var version = 0
    private let lock = NSLock()
    private var names: [String: String] = [:]
    private var asked: Set<String> = []

    func title(for url: URL) -> String {
        let path = url.path
        lock.lock()
        if let hit = names[path] { lock.unlock(); return hit }
        let first = asked.insert(path).inserted
        lock.unlock()
        if first {
            DispatchQueue.global(qos: .utility).async { [self] in
                let name = FileManager.default.displayName(atPath: path)
                lock.lock(); names[path] = name; lock.unlock()
                DispatchQueue.main.async { self.version += 1 }
            }
        }
        return path == "/" ? "/" : url.lastPathComponent
    }
}
