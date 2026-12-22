import AppKit
import Combine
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
    /// How long one question may take before its place is given up (a sleeping disk or share).
    nonisolated(unsafe) static var timeout: TimeInterval = 10
    /// Questions per place whose thread has not returned yet (given up ones included); at this many
    /// the place is skipped until some answer, so abandoned threads cannot pile up.
    nonisolated static let maxStuck = 6

    /// One line (and one count of stuck threads) per place, so a sleeping disk or share holds up
    /// only its own icons, never the local disk's or another share's.
    private final class Lane: @unchecked Sendable {
        let gate = AsyncGate(slots: FileIcons.slots)
        var stuck = 0
    }
    nonisolated(unsafe) private static var lanes: [String: Lane] = [:]
    private static let laneLock = NSLock()

    /// The place a path lives on: the volume under /Volumes, otherwise the startup disk.
    nonisolated static func place(of path: String) -> String {
        let parts = path.split(separator: "/", maxSplits: 3, omittingEmptySubsequences: true)
        if parts.count >= 2, parts[0] == "Volumes" { return "/Volumes/" + parts[1] }
        return "/"
    }
    private static func lane(_ place: String) -> Lane {
        laneLock.lock(); defer { laneLock.unlock() }
        if let l = lanes[place] { return l }
        let l = Lane(); lanes[place] = l
        return l
    }
    private static func stuck(_ lane: Lane, _ delta: Int) -> Int {
        laneLock.lock(); defer { laneLock.unlock() }
        lane.stuck += delta
        return lane.stuck
    }
    nonisolated static func stuckCount(place: String) -> Int { stuck(lane(place), 0) }
    private static func key(_ path: String, _ modified: Date?) -> NSString {
        "\(path)#\(modified?.timeIntervalSinceReferenceDate ?? 0)" as NSString
    }
    nonisolated(unsafe) private static let realCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 4000
        return cache
    }()
    /// Whether the path is a package (app, bundle), asked beside the icon on the same thread; folders
    /// are drawn in the theme colour and packages are not (FolderIcon.icon).
    nonisolated(unsafe) private static let packageCache: NSCache<NSString, NSNumber> = {
        let cache = NSCache<NSString, NSNumber>()
        cache.countLimit = 4000
        return cache
    }()
    /// Per type (or extension) in memory; looking one up never reaches the file system.
    nonisolated(unsafe) private static var typeCache: [String: NSImage] = [:]
    private static let typeLock = NSLock()

    /// What asks the system for a path's icon. Replaceable, for the test's slow loader.
    nonisolated(unsafe) static var loader: @Sendable (String) -> NSImage = { NSWorkspace.shared.icon(forFile: $0) }

    /// What asks the file system whether a path is a package. Replaceable, for tests.
    nonisolated(unsafe) static var packageCheck: @Sendable (String) -> Bool = { NSWorkspace.shared.isFilePackage(atPath: $0) }

    /// BAM-150: the package flag of a path whose real icon was loaded with it; memory only.
    nonisolated static func cachedIsPackage(path: String, modified: Date?) -> Bool? {
        packageCache.object(forKey: key(path, modified))?.boolValue
    }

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

    /// BAM-148: whether a late answer asked for `asked` may be written into a recycled table cell:
    /// only while the row still lists that file and the cell is still the one at that row.
    nonisolated static func mayWrite(asked: URL, shown: URL?, cellIsAtRow: Bool) -> Bool { cellIsAtRow && shown == asked }

    /// The real icon when it was loaded before; memory only.
    /// The key holds the modification date, so a replaced folder or an updated app on the same
    /// path asks again.
    nonisolated static func cached(path: String, modified: Date?) -> NSImage? { realCache.object(forKey: key(path, modified)) }

    /// The real icon of `path`, loaded off the calling thread, on the line of its place. Nil when
    /// the caller is cancelled (scrolled away), when the place does not answer within `timeout`, or
    /// when it already has `maxStuck` unanswered questions. A cancelled caller that still waits leaves
    /// the line; a question already running keeps its place until it answers or times out. A late
    /// answer is still cached, but nothing asks again by itself: the cell shows the type's icon until
    /// it is drawn anew (scrolled back) or the icons are forgotten by a manual reload.
    nonisolated static func real(path: String, modified: Date?, withPackageFlag: Bool = false, refresh: Bool = false) async -> NSImage? {
        if !refresh, let hit = cached(path: path, modified: modified), !withPackageFlag || cachedIsPackage(path: path, modified: modified) != nil { return hit }
        let lane = lane(place(of: path))
        do {
            let load = loader, check = packageCheck
            let boxed: ImageBox? = try await lane.gate.run {
                if stuck(lane, 0) >= maxStuck { return nil }
                // An unstructured Task does not inherit the caller's cancellation: scrolling away
                // must not give up the place while the thread still runs, or quick scrolling fills
                // `stuck` and starves the cells that are visible afterwards. The place is held until
                // the answer or the timeout.
                return try await Task {
                    try await cancellableJob(timeout: timeout) { (done: @escaping @Sendable (ImageBox?) -> Void) in
                        _ = stuck(lane, 1)
                        DispatchQueue.global(qos: .utility).async {
                            let box = ImageBox(image: load(path))
                            if withPackageFlag { packageCache.setObject(NSNumber(value: check(path)), forKey: key(path, modified)) }
                            // Cached here, on the thread, so an answer that arrives after the caller was
                            // cancelled or timed out is kept for the next draw, not thrown away.
                            realCache.setObject(box.image, forKey: key(path, modified))
                            _ = stuck(lane, -1)
                            done(box)
                        }
                        return {}   // a blocked file system call cannot be cancelled; its slot is given up instead
                    }
                }.value
            }
            guard let boxed else { return nil }
            return Task.isCancelled ? nil : boxed.image
        } catch {
            return nil
        }
    }

    /// Bumped by `forgetReal`; visible cells watch it (via `FileIconsRefresh`) and ask again.
    nonisolated(unsafe) private static var generationValue = 0
    nonisolated static var generation: Int { laneLock.lock(); defer { laneLock.unlock() }; return generationValue }

    /// Forgets the real icons and makes visible cells ask again, even when their modification date
    /// did not change. For a manual reload (⌘R, the header buttons, the menu) or when a volume came
    /// or went. The automatic reload of a changed folder must not call it, or icons would be fetched
    /// over and over on a share.
    nonisolated static func forgetReal() {
        realCache.removeAllObjects()
        packageCache.removeAllObjects()
        laneLock.lock(); generationValue += 1; let g = generationValue; laneLock.unlock()
        if Thread.isMainThread { MainActor.assumeIsolated { FileIconsRefresh.shared.generation = g } }
        else { DispatchQueue.main.async { FileIconsRefresh.shared.generation = g } }
    }
}

/// What views watch to learn that the real icons were forgotten.
@MainActor final class FileIconsRefresh: ObservableObject {
    static let shared = FileIconsRefresh()
    @Published var generation = 0
}
