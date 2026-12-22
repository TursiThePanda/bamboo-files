import AppKit
import UniformTypeIdentifiers

/// BAM-147: icons for files without touching the disk while a view is drawn.
/// `quick` is the icon of the file's type, from its name and the flags the listing gave; no
/// question to the file, so it costs nothing on a share. `real` is what NSWorkspace says for the
/// path (a folder's own icon, an app's, a package's); that asks the file system, so it runs on a
/// Dispatch thread, a few at a time on a line of its own (not behind Quick Look thumbnails), and
/// the answer is cached. Both are for any view: the grid uses them now, the list can later.
enum FileIcons {
    /// The slot count of the line for real icons.
    nonisolated static let slots = 3
    nonisolated private static let gate = AsyncGate(slots: slots)
    nonisolated(unsafe) private static let realCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 4000
        return cache
    }()
    /// Per type (or extension) in memory; looking one up never reaches the file system.
    nonisolated(unsafe) private static var typeCache: [String: NSImage] = [:]
    private static let typeLock = NSLock()

    /// What asks the system for a path's icon. Replaceable, for the test's slow loader.
    nonisolated(unsafe) static var loader: @Sendable (String) -> NSImage = { NSWorkspace.shared.icon(forFile: $0) }

    private struct ImageBox: @unchecked Sendable { let image: NSImage }

    /// The icon of the file's type, by its name only. Safe on any thread.
    nonisolated static func quick(name: String, isDirectory: Bool, isPackage: Bool) -> NSImage {
        let ext = (name as NSString).pathExtension.lowercased()
        let key = isDirectory && !isPackage ? "/folder" : (isDirectory ? "/package." : ".") + ext
        typeLock.lock()
        if let hit = typeCache[key] { typeLock.unlock(); return hit }
        typeLock.unlock()
        let type: UTType
        if isDirectory && !isPackage {
            type = .folder
        } else {
            type = (ext.isEmpty ? nil : UTType(filenameExtension: ext)) ?? (isPackage ? .package : .data)
        }
        let image = NSWorkspace.shared.icon(for: type)
        typeLock.lock()
        typeCache[key] = image
        typeLock.unlock()
        return image
    }

    /// A file that got a picture never asks for its icon; a folder (or app, package) asks at once,
    /// because no picture is made for it; a file without a picture asks after the picture's answer.
    nonisolated static func asksForRealIcon(isDirectory: Bool, gotPicture: Bool) -> Bool { isDirectory || !gotPicture }

    /// The real icon when it was loaded before; memory only.
    nonisolated static func cached(path: String) -> NSImage? { realCache.object(forKey: path as NSString) }

    /// The real icon of `path`, loaded off the calling thread. Nil when the caller is cancelled
    /// (scrolled away) before or while it waits; the work that already started finishes and is
    /// cached for the next time.
    nonisolated static func real(path: String) async -> NSImage? {
        if let hit = cached(path: path) { return hit }
        do {
            let load = loader
            let boxed: ImageBox = try await gate.run {
                try await offMainBlocking(qos: .utility) { ImageBox(image: load(path)) }
            }
            realCache.setObject(boxed.image, forKey: path as NSString)
            return Task.isCancelled ? nil : boxed.image
        } catch {
            return nil
        }
    }

    /// Forgets the real icons, for example when a folder's icon was changed.
    nonisolated static func forgetReal() { realCache.removeAllObjects() }
}
