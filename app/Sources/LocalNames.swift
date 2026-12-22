import Foundation

/// BAM-150: the name a tab shows for a local folder, without asking the disk while a view is drawn
/// (`FileManager.displayName(atPath:)` reads the file). The folder's own name shows at once; the
/// real display name (the disk's name for "/", a localized name) is asked on a background queue,
/// once per path, and views watching `version` draw again when it arrives.
/// `forget()` (a manual reload, a volume that came, went or was renamed) lets each path be asked
/// once more; the name known so far stays on screen until the new one arrives.
final class LocalNames: ObservableObject, @unchecked Sendable {
    static let shared = LocalNames()
    @Published private(set) var version = 0
    private let lock = NSLock()
    private var names: [String: String] = [:]
    private var asked: Set<String> = []
    private let resolve: @Sendable (String) -> String
    /// Runs on the main queue after a name arrived and `version` was raised (the tests wait on it).
    nonisolated(unsafe) var onArrival: (() -> Void)?

    init(resolve: @escaping @Sendable (String) -> String = LocalNames.diskName) {
        self.resolve = resolve
    }

    /// The disk's name for a path. A package keeps its name on disk: its display name may drop the extension.
    @Sendable static func diskName(_ path: String) -> String {
        let url = URL(fileURLWithPath: path)
        if (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true { return url.lastPathComponent }
        return FileManager.default.displayName(atPath: path)
    }

    func title(for url: URL) -> String {
        let path = url.path
        lock.lock()
        let known = names[path]
        let first = asked.insert(path).inserted
        lock.unlock()
        if first {
            DispatchQueue.global(qos: .utility).async { [self] in
                let name = resolve(path)
                lock.lock(); names[path] = name; lock.unlock()
                DispatchQueue.main.async {
                    self.version += 1
                    self.onArrival?()
                }
            }
        }
        return known ?? (path == "/" ? "/" : url.lastPathComponent)
    }

    /// Forgets that paths were asked; names already known stay until the new answer replaces them.
    func forget() {
        lock.lock(); asked.removeAll(); lock.unlock()
        if Thread.isMainThread { version += 1 } else { DispatchQueue.main.async { self.version += 1 } }
    }
}
