import AppKit
import AVKit
import CoreImage
import ImageIO
import os
import SwiftUI
import UniformTypeIdentifiers

/// The built-in image viewer (David 2026-12-06): one window that steps through the pictures of a
/// folder in the order the tab shows them. A double click or Return on a picture opens it, unless
/// Settings picks another app for pictures.
///
/// Rotating writes the turn into the file. JPEG, HEIC, PNG, TIFF and PSD keep the pixels and only
/// get a new orientation tag (CGImageDestinationCopyImageSource), so nothing is re-compressed.
/// Formats ImageIO cannot do that for (RAW, WebP, GIF, BMP) are not rotated.
@MainActor
enum ImageViewer {
    private static var window: ViewerWindow?
    private static var model: ViewerModel?

    private final class UndoTarget {}
    /// Rotation undo needs a target that lives as long as the app: the undo manager does not keep
    /// its target, and the viewer may be closed by the time ⌘Z is pressed in the browser.
    private static let undoTarget = UndoTarget()

    /// Registers Edit > Undo for a rotation (and, while undoing, the redo) and shows the file again.
    static func rotated(_ url: URL, clockwise: Bool, stamp: FileStamp? = nil, in given: UndoManager? = nil) {
        model?.refresh(url, stamp: stamp)
        guard let manager = given ?? FileUndo.current else { return }
        manager.registerUndo(withTarget: undoTarget) { _ in
            MainActor.assumeIsolated {
                // The redo must be registered while the undo runs, so it is registered first and
                // the file is turned after.
                registerOnly(url, clockwise: !clockwise, in: manager)
                turnBack(url, clockwise: !clockwise)
            }
        }
        manager.setActionName(String(localized: "Rotate"))
    }

    private static func registerOnly(_ url: URL, clockwise: Bool, in manager: UndoManager) {
        manager.registerUndo(withTarget: undoTarget) { _ in
            MainActor.assumeIsolated {
                registerOnly(url, clockwise: !clockwise, in: manager)
                turnBack(url, clockwise: !clockwise)
            }
        }
        manager.setActionName(String(localized: "Rotate"))
    }

    /// The turn of an undo or redo, off the main thread. A large picture on a share takes
    /// seconds, and an earlier rotation may still be writing: the window must not freeze for it.
    /// It waits for the undo steps before it: with the picture just coming back from the Trash, a
    /// turn that ran at once found no file and said that it cannot be rotated.
    private static func turnBack(_ url: URL, clockwise: Bool) {
        let turn = FileUndo.afterEarlierSteps(on: [url]) { () -> Result<FileStamp?, Error> in
            do { return .success(try await offMainBlocking { try ImageFile.rotate(url, clockwise: clockwise) }) } catch { return .failure(error) }
        }
        Task { @MainActor in
            switch await turn.value {
            case .success(let stamp): model?.refresh(url, stamp: stamp)
            case .failure(let error):
                model?.refresh(url)
                Alerts.error(String(localized: "Could not rotate “\(url.lastPathComponent)”", comment: "%@ is a file name"), error)
            }
        }
    }

    /// Cheap check for the context menu (by extension, no decoder call): a picture of a kind that
    /// can be turned without re-saving. A file the decoder then refuses (a HEIC with several
    /// pictures) is reported when the turn is tried.
    static func canOfferRotate(_ item: FileItem) -> Bool {
        guard item.url.isFileURL, !item.isDirectory,
              let type = UTType(filenameExtension: item.url.pathExtension) else { return false }
        return [UTType.jpeg, .heic, .heif, .png, .tiff, UTType("com.adobe.photoshop-image")].contains { $0.map(type.conforms(to:)) ?? false }
    }

    /// Rotate Left / Right from the context menu, for every picture selected (Finder's Quick
    /// Action). The files are turned one after the other off the main thread and registered
    /// together for Edit > Undo, so one ⌘Z undoes the batch. A failure is shown once.
    static func rotateFiles(_ urls: [URL], clockwise: Bool) {
        Task { @MainActor in
            var done: [(url: URL, stamp: FileStamp?)] = []
            var failure: (URL, Error)?
            for url in urls {
                do {
                    let stamp = try await offMainBlocking { try ImageFile.rotate(url, clockwise: clockwise) }
                    done.append((url, stamp))
                } catch { failure = failure ?? (url, error) }
            }
            for one in done { rotated(one.url, clockwise: clockwise, stamp: one.stamp) }
            if let (url, error) = failure {
                Alerts.error(String(localized: "Could not rotate “\(url.lastPathComponent)”", comment: "%@ is a file name"), error)
            }
        }
    }

    static func isImage(_ item: FileItem) -> Bool {
        item.url.isFileURL && !item.isDirectory && PictureOpener.pictureType(item.url) != nil
    }

    /// A video file (QuickTime, MP4, ...): the viewer plays these beside the pictures (BAM-51).
    /// Audio-only files are not videos: Bamboo is not a music player.
    static func isVideo(_ item: FileItem) -> Bool { item.url.isFileURL && !item.isDirectory && VideoFile.isVideo(item.url) }

    /// What the viewer steps through: pictures and videos.
    static func isMedia(_ item: FileItem) -> Bool { isImage(item) || isVideo(item) }

    /// The window keeps its own size: by default a hosting view shrinks it to fit its content.
    private static func host(_ model: ViewerModel) -> NSView {
        let view = NSHostingView(rootView: ViewerView(model: model).bambooTinted())
        view.sizingOptions = []
        // In a plain container the window keeps its size; a hosting view as the content view
        // shrank the window to what SwiftUI thought the content needed.
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 720))
        view.frame = container.bounds
        view.autoresizingMask = [.width, .height]
        container.addSubview(view)
        return container
    }

    static func opener(for url: URL) -> PictureOpener {
        PictureOpener.of(PictureOpener.pictureType(url), choice: Settings.shared.imageApp, ownApp: Settings.shared.ownAppPictureTypes)
    }

    /// Double-click or Return on a picture: the viewer, the default app of its type or the app chosen in Settings.
    static func openPicture(_ item: FileItem, among items: [FileItem]) {
        switch opener(for: item.url) {
        case .viewer:
            open(item, among: items)
        case .app(let path) where FileManager.default.fileExists(atPath: path):
            NSWorkspace.shared.open([item.url], withApplicationAt: URL(fileURLWithPath: path), configuration: NSWorkspace.OpenConfiguration())
        case .app, .systemDefault:
            NSWorkspace.shared.open(item.url)
        }
    }

    /// Apps that open JPEG pictures, for the choice in Settings.
    static var pictureApps: [URL] {
        let own = Bundle.main.bundleURL.standardizedFileURL
        var seen = Set<String>()
        return NSWorkspace.shared.urlsForApplications(toOpen: .jpeg)
            .filter { $0.standardizedFileURL != own && seen.insert($0.lastPathComponent).inserted }
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    /// Opens `item` with the other pictures of `items` (the tab's list, in its order) to step through.
    static func open(_ item: FileItem, among items: [FileItem]) {
        let urls = items.filter(isMedia).map(\.url)
        let start = urls.firstIndex(of: item.url) ?? 0
        let model = ViewerModel(urls: urls.isEmpty ? [item.url] : urls, index: start)
        if let window {
            // A move that the one before still has under way must not close the window that is not its own any more (#37).
            self.model?.stopObserving()
            self.model?.window = nil
            self.model = model
            model.window = window
            window.model = model
            if window.isKeyWindow { ViewerFocus.shared.model = model }
            window.contentView = host(model)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let w = ViewerWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 720),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        // The header shows the name; the title stays for the Window menu and Mission Control.
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        // Empty: it only makes the title bar as tall as the header, so the window buttons sit in its row.
        w.toolbar = NSToolbar(identifier: "ImageViewer")
        w.toolbarStyle = .unified
        w.appearance = NSAppearance(named: .darkAqua)
        w.collectionBehavior.insert(.fullScreenPrimary)
        w.minSize = NSSize(width: 480, height: 360)
        w.setFrameAutosaveName("ImageViewer")
        w.model = model
        w.delegate = w
        w.contentView = host(model)
        if !w.setFrameUsingName("ImageViewer") { w.center() }
        window = w
        self.model = model
        model.window = w
        let token = ObserverToken()
        token.value = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
            MainActor.assumeIsolated { self.model?.stopObserving(); window = nil; self.model = nil; ViewerFocus.shared.model = nil }
            if let value = token.value { NotificationCenter.default.removeObserver(value) }
            token.value = nil
        }
        w.makeKeyAndOrderFront(nil)
    }
}

// MARK: - Model

/// The viewer that is in front, for the Picture menu (nil while another window is key).
@MainActor
final class ViewerFocus: ObservableObject {
    static let shared = ViewerFocus()
    @Published var model: ViewerModel?
}

@MainActor
final class ViewerModel: ObservableObject {
    @Published private(set) var urls: [URL]
    @Published private(set) var index: Int
    @Published private(set) var image: NSImage?
    /// The animation of the current picture, once the service has decoded it; the still is shown until then.
    @Published private(set) var animation: ViewerAnimation?
    /// A small copy of the picture, blurred behind it.
    @Published private(set) var backdrop: NSImage?
    @Published var fullScreen = false
    @Published private(set) var details: DetailGroup?
    /// Size and modification date of the current file, read off the main thread.
    @Published private(set) var fileSize: Int64?
    @Published private(set) var fileModified: Date?
    /// Whether the current file's kind can be turned without re-saving it, read off the main thread.
    @Published private(set) var rotatable = false
    @Published private(set) var failed = false
    /// The current file is a video: the player is shown instead of the picture.
    @Published private(set) var video = false
    /// False for a video AVFoundation cannot play (MKV, AVI...): the poster and a link are shown.
    /// Nil until the decoder service has looked at the file.
    @Published private(set) var videoPlayable: Bool?
    /// One player for the whole window, so that unmuting stays when a photo comes between two videos.
    let player: AVPlayer = { let p = AVPlayer(); p.isMuted = true; return p }()
    /// The name in the header is being edited (a click on it, or Picture > Rename…).
    @Published var renaming = false {
        didSet { if oldValue, !renaming { renameEnded = Date() } }
    }
    /// When the last rename ended. The Esc that ends a rename also reaches the window afterwards,
    /// and must not close it.
    private(set) var renameEnded = Date.distantPast
    @Published var message: String? {
        // VoiceOver says what happened (renamed, moved, an error); the text is only on screen.
        // It goes by itself after a while, longer texts later (#46).
        didSet {
            messageEnd?.cancel()
            guard let message else { return }
            AccessibilityNotification.Announcement(message).post()
            messageEnd = Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(4, Double(message.count) / 12)))
                if !Task.isCancelled { self?.message = nil }
            }
        }
    }
    private var messageEnd: Task<Void, Never>?
    @Published var showInfo = UserDefaults.standard.bool(forKey: "viewerShowInfo") {
        didSet { UserDefaults.standard.set(showInfo, forKey: "viewerShowInfo") }
    }
    @Published var showStrip = UserDefaults.standard.object(forKey: "viewerShowStrip") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showStrip, forKey: "viewerShowStrip") }
    }
    /// What the thumbnails and info commands are called now, in the header and the Picture menu.
    var stripTitle: LocalizedStringKey { showStrip ? "Hide Thumbnails" : "Show Thumbnails" }
    var infoTitle: LocalizedStringKey { showInfo ? "Hide Info" : "Show Info" }
    /// Commands for the canvas (fit, actual size, zoom); the counter makes each one a change.
    @Published var zoom = ZoomCommand(kind: .fit, serial: 0)
    /// Thumbnails for the strip. A cache with a limit: a folder of thousands of photos must not
    /// keep every one of them.
    let thumbnails: NSCache<NSURL, NSImage> = {
        let cache = NSCache<NSURL, NSImage>()
        cache.countLimit = 400
        return cache
    }()
    /// Bumped when a file changes (rotated), so its thumbnail is made again.
    @Published private(set) var revisions: [URL: Int] = [:]
    /// Lengths of the videos seen in the strip, in seconds.
    let durations = NSCache<NSURL, NSNumber>()
    weak var window: NSWindow?
    /// Screen-sized decodes of the current picture and its neighbours.
    private var cache: [URL: NSImage] = [:]
    /// What each of those files looked like just before it was decoded (BAM-153): trash, move and
    /// rename only act on a file that still fits it. Also kept for a picture that did not decode.
    private var stamps: [URL: FileStamp] = [:]
    /// The files a trash, move or rename is working on (BAM-154): a press on one of them says so,
    /// the other pictures are not held up (a copy to another disk takes minutes).
    private var busy = BusyFiles()
    /// Rotations still being written, with the stamp of the file each leaves. Move to Trash, Move
    /// and Rename wait for them: the turned file is the one meant, and Undo has to know the turn first.
    private var turning: [URL: Task<FileStamp?, Never>] = [:]
    /// The picture whose full-size decode was asked for (zoomed past the fitted size).
    private var sharp: URL?
    private var loadTask: Task<Void, Never>?
    private var infoTask: Task<Void, Never>?
    private var backdropTask: Task<Void, Never>?
    private var sharpTask: Task<Void, Never>?
    private var animationTask: Task<Void, Never>?

    struct ZoomCommand: Equatable { enum Kind { case fit, actual, zoomIn, zoomOut }; var kind: Kind; var serial: Int }

    /// Every picture the window was opened with, so one that comes back finds its place (BAM-152).
    private var list: ViewerList
    private var moveObservation: MoveObservation?
    private var own = OwnMoves()

    init(urls: [URL], index: Int) {
        self.urls = urls
        self.list = ViewerList(urls)
        self.index = index
        load()
        moveObservation = MoveObservation(NotificationCenter.default.addObserver(
            forName: .filesMovedByUndo, object: nil, queue: .main) { [weak self] note in
            guard let steps = note.object as? [FileUndo.Step] else { return }
            MainActor.assumeIsolated { self?.undone(steps) }
        })
    }

    /// The window closed: stop listening for Undo and Redo.
    func stopObserving() { moveObservation = nil }

    var current: URL? { urls.indices.contains(index) ? urls[index] : nil }

    func step(_ delta: Int) { go(to: index + delta) }

    func go(to newIndex: Int) {
        guard !urls.isEmpty else { return }
        let clamped = min(max(newIndex, 0), urls.count - 1)
        guard clamped != index else { return }
        index = clamped
        renaming = false
        load()
    }

    func command(_ kind: ZoomCommand.Kind) { zoom = ZoomCommand(kind: kind, serial: zoom.serial + 1) }

    /// The longest side of the largest screen in pixels: pictures are decoded at most this big,
    /// so a 100-megapixel panorama does not take gigabytes. Zooming past the fitted size asks
    /// for the full size (`wantFullSize`).
    private static var screenPixels: Int {
        Int(NSScreen.screens.map { max($0.frame.width, $0.frame.height) * $0.backingScaleFactor }.max() ?? 3000)
    }

    /// Counts the steps through the folder (see `load`).
    private final class Generation: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        var value: Int { lock.lock(); defer { lock.unlock() }; return n }
        func next() -> Int { lock.lock(); defer { lock.unlock() }; n += 1; return n }
    }
    private nonisolated static let generation = Generation()
    /// At most two picture decodes are in the service at once, so a burst of steps cannot fill it.
    /// A waiter holds no thread, and each volume has a line of its own: a share that has stopped answering
    /// must take neither the app's threads nor the pictures on other disks with it (#110).
    private nonisolated static func decodeSlots(for url: URL) -> AsyncGate {
        let volume = VolumeGate.mountPoint(of: url.plainPath) ?? "/"
        return gates.withLock { all in
            if let gate = all[volume] { return gate }
            let gate = AsyncGate(slots: 2)
            all[volume] = gate
            return gate
        }
    }
    private nonisolated static let gates = OSAllocatedUnfairLock(initialState: [String: AsyncGate]())

    /// Decodes the picture off the main thread; the neighbours are decoded too, so stepping is
    /// instant. Stepping on cancels what is no longer wanted.
    func load(fresh: Bool = false) {
        guard let url = current else { image = nil; return }
        message = nil
        failed = false
        sharp = nil
        sharpTask?.cancel()
        if fresh { cache[url] = nil; stamps[url] = nil; thumbnails.removeObject(forKey: url as NSURL); revisions[url, default: 0] += 1 }
        image = cache[url]
        command(.fit)
        video = VideoFile.isVideo(url)
        videoPlayable = nil
        if video {
            Task {
                let playable = await VideoFile.info(url)?.playable ?? false
                if url == current { videoPlayable = playable }
            }
        }
        loadTask?.cancel()
        // BAM-35: a decode in the service cannot be called back, but one that has not started
        // can be skipped. Every step bumps the generation; queued work of an older one returns at once.
        let generation = Self.generation.next()
        let limit = Self.screenPixels
        let wanted = [index, index + 1, index - 1].filter(urls.indices.contains).map { urls[$0] }
        // Now, not only when all is loaded: stepping on before that left every picture passed in memory (#34).
        let keep = Set(wanted)
        cache = cache.filter { keep.contains($0.key) }
        stamps = stamps.filter { keep.contains($0.key) }
        loadTask = Task {
            for target in wanted where cache[target] == nil {
                let decoded: NSImage?
                var stamp: FileStamp?
                if VideoFile.isVideo(target) {
                    stamp = (try? await VolumeGate.shared.run(on: target) { try? FileStamp.look(target).get() }) ?? nil
                    if Task.isCancelled { return }
                    // Kept at once: a video that is playing may be trashed before its poster is
                    // ready (BAM-154). A picture still is not stamped before it has been decoded.
                    if !Task.isCancelled, let stamp { stamps[target] = stamp }
                    decoded = await VideoFile.poster(target, maxPixels: limit)
                } else {
                    // The picture shown comes first; the neighbours are only a prefetch and yield to it.
                    let qos: DispatchQoS.QoSClass = target == current ? .userInitiated : .utility
                    let stampBox = StampBox()
                    decoded = (try? await Self.decodeSlots(for: target).run { try await VolumeGate.shared.run(on: target, qos: qos) { () -> NSImage? in
                        guard Self.generation.value == generation else { return nil }
                        // Taken before the decode: a change in between shows at the next check.
                        if case .success(let taken) = FileStamp.look(target) { stampBox.value = taken }
                        return ImageFile.decode(target, maxPixels: limit)
                    } }) ?? nil
                    stamp = stampBox.value
                }
                if Task.isCancelled { return }
                if let stamp { stamps[target] = stamp }
                if let decoded { cache[target] = decoded }
                if target == current {
                    image = decoded
                    failed = decoded == nil
                    command(.fit)
                }
            }
        }
        animation = nil
        animationTask?.cancel()
        animationTask = video ? nil : Task {
            // Stepping quickly: only the picture the user stays on asks for its extras.
            guard (try? await Task.sleep(for: .milliseconds(200))) != nil else { return }
            let found = (try? await VolumeGate.shared.run(on: url, qos: .utility) { ImageFile.animation(url, maxPixels: limit) }) ?? nil
            if !Task.isCancelled, url == current { animation = found }
        }
        backdropTask?.cancel()
        backdropTask = Task {
            // Stepping quickly: only the picture the user stays on asks for its extras.
            guard (try? await Task.sleep(for: .milliseconds(200))) != nil else { return }
            let small: NSImage?
            if VideoFile.isVideo(url) {
                small = await VideoFile.poster(url, maxPixels: 96).flatMap(ImageFile.blurred)
            } else {
                small = (try? await VolumeGate.shared.run(on: url, qos: .utility) { ImageFile.thumbnail(url, size: 96).flatMap(ImageFile.blurred) }) ?? nil
            }
            if !Task.isCancelled, url == current { backdrop = small }
        }
        details = nil
        fileSize = nil
        fileModified = nil
        // The same picture loaded again after a turn can be turned again at once.
        if !fresh { rotatable = false }
        infoTask?.cancel()
        infoTask = Task {
            // Stepping quickly: only the picture the user stays on asks for its extras.
            guard (try? await Task.sleep(for: .milliseconds(200))) != nil else { return }
            let facts = try? await VolumeGate.shared.run(on: url, qos: .utility) { () -> (Bool, Int64?, Date?, String?) in
                var fresh = url
                fresh.removeAllCachedResourceValues()
                let v = try? fresh.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                // A video is not turned: the player applies the phone's own rotation.
                return (!VideoFile.isVideo(url) && ImageFile.canRotate(url), v?.fileSize.map(Int64.init), v?.contentModificationDate, ImageFile.turnedDimensions(url))
            }
            guard !Task.isCancelled, url == current, let facts else { return }
            rotatable = facts.0
            fileSize = facts.1
            fileModified = facts.2
            var found = await FileDetails.loadOffMain(url)
            // The details give the size as stored. Beside a picture shown turned (after Rotate, or
            // a phone photo taken upright) the viewer says the size as shown.
            if let turned = facts.3, let i = found?.rows.firstIndex(where: { $0.label == String(localized: "Dimensions") }) {
                found?.rows[i].value = turned
            }
            if !Task.isCancelled, url == current { details = found }
        }
    }

    /// Zoomed past the fitted size: the current picture at its full size, so it stays sharp.
    func wantFullSize() {
        guard let url = current, sharp != url, animation == nil, let shown = image, !failed,
              let rep = shown.representations.first,
              rep.pixelsWide < Int(shown.size.width.rounded()) || rep.pixelsHigh < Int(shown.size.height.rounded()) else { return }
        sharp = url
        sharpTask = Task {
            let full = (try? await VolumeGate.shared.run(on: url) { ImageFile.decode(url, maxPixels: ImageFile.largestDecode) }) ?? nil
            if !Task.isCancelled, url == current, let full { image = full }
        }
    }

    /// A file changed on disk (rotated): show it again.
    /// `stamp`: the file as Bamboo itself has just written it, so the next action need not wait
    /// until the picture is loaded again.
    func refresh(_ url: URL, stamp: FileStamp? = nil) {
        if url == current { load(fresh: true); stamps[url] = stamp; return }
        cache[url] = nil
        stamps[url] = nil
        thumbnails.removeObject(forKey: url as NSURL)
        revisions[url, default: 0] += 1
    }

    // MARK: Changes

    /// Rotation runs off the main thread: a large TIFF or a picture on a share takes a while.
    /// Two quick presses each start one; the second waits for the first and reads what it wrote.
    func rotate(clockwise: Bool) {
        guard let url = current, rotatable else { return }
        guard !busy.contains(url) else { refuseBusy(); return }
        let earlier = turning[url]
        let turn = Task { () -> FileStamp? in
            let before = await earlier?.value
            do {
                let stamp = try await offMainBlocking { try ImageFile.rotate(url, clockwise: clockwise) }
                ImageViewer.rotated(url, clockwise: clockwise, stamp: stamp)
                return stamp
            } catch {
                message = error.localizedDescription
                return before ?? nil
            }
        }
        turning[url] = turn
        Task {
            _ = await turn.value
            if turning[url] == turn { turning[url] = nil }
        }
    }

    /// What the file has to look like for an action on the picture. `stamp` is the one of the
    /// picture on screen; a rotation that is still being written gives a newer one.
    private func settled(_ stamp: FileStamp?, after turn: Task<FileStamp?, Never>?) async -> FileStamp? {
        guard let turn else { return stamp }
        return await turn.value ?? stamp
    }

    /// Before a trash, a move or a rename: is the file at the name still the one on screen? Another
    /// app, Finder or another computer can have deleted it and renamed a second file to its name
    /// (BAM-153). The disk is asked off the main thread, and a share that does not answer is
    /// given up on after a few seconds. When it is not the same, or it cannot be found out, nothing
    /// is done: the picture is loaded again and the message says so.
    ///
    /// The person may have stepped to another picture while the disk was asked. The action was
    /// meant for the picture it was asked for, so it goes on if that file is the same (#39); if
    /// not, `refused` is the message: it names the file, since another picture is on screen.
    private func confirmShown(_ url: URL, stamp: FileStamp?, refused: String) async -> Bool {
        let verdict = await FileStamp.verdict(of: url, against: stamp)
        if verdict == .gone, urls.contains(url) {
            // Deleted outside Bamboo, for certain: it leaves the strip, and the person is told (BAM-154).
            let last = urls == [url]
            remove(url)
            message = String(localized: "This file no longer exists. It was taken out of the strip.")
            // The window closes with its last picture and the message with it: say it in an alert (BAM-155).
            if last {
                Alerts.error(String(localized: "This file no longer exists"),
                             detail: String(localized: "It was deleted outside Bamboo Files. The window is closed because there is nothing left to show."))
            }
            return false
        }
        if url != current {
            if verdict == .same { return true }
            message = refused
            return false
        }
        if verdict == .same { return true }
        load(fresh: true)
        message = verdict == .differs
            ? String(localized: "This file was changed or replaced outside the viewer. Nothing was done; the picture is loaded again.")
            : String(localized: "The viewer could not check the file on disk. Nothing was done; the picture is loaded again.")
        return false
    }

    /// Marks the picture busy, or tells the person why nothing happens.
    private func begin(_ url: URL) -> Bool {
        guard busy.begin(url) else { refuseBusy(); return false }
        return true
    }

    private func refuseBusy() {
        message = String(localized: "This picture is still being checked, moved or renamed. Wait until it is done.")
    }

    func trash() {
        guard let url = current, begin(url) else { return }
        // Taken now: the picture may leave the screen, and the cache with it, while the disk is asked.
        let shown = stamps[url], turn = turning[url]
        Task {
            // Released once, by hand: the loop below runs on after the lock is let go, and a
            // second action on the same picture may hold it by then.
            let refused = String(localized: "“\(url.lastPathComponent)” was not deleted: it was changed outside the viewer, or could not be checked.", comment: "%@ is a file name")
            let stamp = await settled(shown, after: turn)
            guard await confirmShown(url, stamp: stamp, refused: refused) else { busy.end(url); return }
            // A share without a Trash asks first (the file may be changed meanwhile: it is looked at
            // again after the answer) and deletes in the background (BAM-154).
            // The strip learns of the trash from the undo step (FileUndo.moved announces it).
            FileQueue.trash([url], stillSame: { FileStamp.mayDelete($0, stamp: stamp) })
            // Waiting is not work on the file: another press may go on.
            busy.end(url)
            // A share without a Trash asks first and deletes in the background: look again later.
            for wait in [0, 1, 4] {
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                // Only a file that is certainly gone leaves; a disk pulled out meanwhile says nothing (BAM-155).
                if await FileStamp.vanished(url) { remove(url); return }
            }
        }
    }

    func move(to folder: URL) {
        guard let url = current else { return }
        if folder.plainPath == url.deletingLastPathComponent().plainPath { return }
        let target = folder.appendingPathComponent(url.lastPathComponent)
        guard begin(url) else { return }
        // Taken now, as in trash().
        let shown = stamps[url], turn = turning[url]
        // To another disk this is a copy: off the main thread. Only this picture waits for it.
        Task {
            defer { busy.end(url) }
            let refused = String(localized: "“\(url.lastPathComponent)” was not moved: it was changed outside the viewer, or could not be checked.", comment: "%@ is a file name")
            let stamp = await settled(shown, after: turn)
            guard await confirmShown(url, stamp: stamp, refused: refused) else { return }
            do {
                try await offMain {
                    if FileManager.default.fileExists(atPath: target.path) {
                        throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: target.path])
                    }
                    RenameWork.shared.begin()   // to another disk it is a copy: quitting waits for it (#119)
                    defer { RenameWork.shared.end() }
                    try WholeMove.move(url, to: target, toPhone: Phones.contains(target), fromPhone: Phones.contains(url))
                }
                // The strip first, so the announcement of the undo step finds nothing left to do.
                remove(url)
                own.expect(from: url, to: target)
                FileUndo.moved([FileUndo.Step(from: url, to: target)],
                               action: String(localized: "Move", comment: "Undo action name (Edit > Undo Move)"))
                message = String(localized: "Moved to “\(folder.lastPathComponent)”.")
            } catch {
                message = error.localizedDescription
            }
        }
    }

    func chooseFolderAndMove() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = String(localized: "Move Here")
        panel.directoryURL = current?.deletingLastPathComponent()
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        move(to: folder)
    }

    /// Renames the picture; only the name, the extension stays (a new extension would not convert it).
    func rename(to newName: String) {
        guard let url = current else { return }
        let name = newName.trimmingCharacters(in: .whitespaces)
        let ext = url.pathExtension
        let file = ext.isEmpty ? name : "\(name).\(ext)"
        guard !name.isEmpty, file != url.lastPathComponent else { return }
        if name.contains("/") || name.contains(":") || name.hasPrefix(".") {
            message = String(localized: "A name cannot contain “/” or “:” or start with a dot.")
            return
        }
        let target = url.deletingLastPathComponent().appendingPathComponent(file)
        guard begin(url) else { return }
        // Taken now, as in trash().
        let shown = stamps[url], turn = turning[url]
        Task {
            defer { busy.end(url) }
            let refused = String(localized: "“\(url.lastPathComponent)” was not renamed: it was changed outside the viewer, or could not be checked.", comment: "%@ is a file name")
            let stamp = await settled(shown, after: turn)
            guard await confirmShown(url, stamp: stamp, refused: refused) else { return }
            // A change of case only ("IMG" to "img") is the same file on this disk, not a clash.
            let sameFile = target.path.lowercased() == url.path.lowercased()
            do {
                let taken = try await offMain { () -> Bool in
                    if !sameFile, FileManager.default.fileExists(atPath: target.path) { return true }
                    try FileManager.default.moveItem(at: url, to: target)
                    return false
                }
                if taken {
                    message = String(localized: "“\(file)” already exists in this folder.")
                    return
                }
                // The strip first, so the announcement of the undo step finds nothing left to do.
                replace(url, with: target)
                own.expect(from: url, to: target)
                FileUndo.moved([FileUndo.Step(from: url, to: target)],
                               action: String(localized: "Rename", comment: "Undo action name (Edit > Undo Rename)"))
                message = String(localized: "Renamed to “\(file)”.")
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func replace(_ old: URL, with new: URL) {
        guard urls.contains(old) else { return }
        list.select(at: index)
        list.rename(old, to: new)
        urls = list.urls
        if let i = list.selectedIndex { index = i }
        moveCaches(from: old, to: new)
    }

    private func moveCaches(from old: URL, to new: URL) {
        // Whatever was cached under the new name belonged to another file.
        cache[new] = cache.removeValue(forKey: old)
        stamps[new] = stamps.removeValue(forKey: old)
        thumbnails.removeObject(forKey: new as NSURL)
        if let thumb = thumbnails.object(forKey: old as NSURL) { thumbnails.setObject(thumb, forKey: new as NSURL) }
        thumbnails.removeObject(forKey: old as NSURL)
        revisions[new, default: 0] += 1
    }

    /// Edit > Undo or Redo moved files: a picture that came back is in the strip again at its
    /// old place, one that went (Redo) leaves it, one renamed back has its old name. The picture
    /// being looked at stays selected. Nothing reads the folder: only the moves are looked at.
    /// A name that is in a move may belong to another file now, so nothing cached under it is kept.
    func undone(_ steps: [FileUndo.Step]) {
        let shown = current
        let shownImage = shown.flatMap { cache[$0] }
        // The viewer's own rename and move are in the strip already.
        let moves = own.consume(steps.map { (from: $0.from, to: $0.to) })
        guard !moves.isEmpty else { return }
        let (next, shownIndex, proceed) = list.afterUndo(moves, shownIndex: index)
        // Moves of other files change nothing here; a move that touches a name of the strip is read
        // again even when no name changed, since another file may be under it now.
        guard proceed else { return }
        list = next
        // Only names of the strip: a batch may have moved thousands of other files (#38).
        let strip = Set(urls).union(next.urls)
        let touched = Set(moves.flatMap { [$0.from, $0.to] }).intersection(strip)
        for url in touched {
            cache[url] = nil
            stamps[url] = nil
            thumbnails.removeObject(forKey: url as NSURL)
            durations.removeObject(forKey: url as NSURL)
            revisions[url, default: 0] += 1
        }
        // A decode of a neighbour begun before the move may hold the old file under a name that is another file now.
        loadTask?.cancel()
        _ = Self.generation.next()
        urls = next.urls
        if urls.isEmpty { window?.close(); return }
        if let i = shownIndex {
            index = i
            let now = urls[i]
            if now == shown, !touched.contains(now) { if shownImage == nil { load() }; return }
            // A changed name always reloads: what was decoded may belong to a file that is gone.
            load()
        } else {
            // The picture on screen went: the one that takes its place is shown.
            index = min(index, urls.count - 1)
            renaming = false
            load()
        }
    }

    /// Takes a picture that was trashed or moved out of the list; the window closes with the last one.
    private func remove(_ url: URL) {
        guard let i = urls.firstIndex(of: url) else { return }
        cache[url] = nil
        stamps[url] = nil
        thumbnails.removeObject(forKey: url as NSURL)
        list.remove(url)
        urls = list.urls
        if urls.isEmpty { window?.close(); return }
        if i < index {
            index -= 1
        } else if i == index {
            index = min(index, urls.count - 1)
            load()
        }
    }
}

// MARK: - Files

/// The pictures of an animated file and how long each one stays.
struct ViewerAnimation: @unchecked Sendable {
    let images: [NSImage]
    let delays: [Double]
}

/// Videos in the viewer (BAM-51). The decoder service parses the file (duration, tracks, poster frame);
/// only AVPlayer opens it in the app, to play it. Containers AVFoundation cannot read (MKV, AVI) give the
/// service no answer: the viewer then shows a link to open the file elsewhere.
enum VideoFile {
    /// Extensions that are also used for something else (.ts: TypeScript or MPEG transport stream).
    private static let notVideo: Set<String> = ["ts"]

    /// Video codecs AVPlayer plays on every Mac; anything else is offered to another app.
    private static let playableCodecs: Set<Int> = Set([
        kCMVideoCodecType_H264, kCMVideoCodecType_HEVC, kCMVideoCodecType_MPEG4Video, kCMVideoCodecType_JPEG,
        kCMVideoCodecType_AppleProRes422, kCMVideoCodecType_AppleProRes4444, kCMVideoCodecType_AppleProRes422HQ,
        kCMVideoCodecType_AppleProRes422LT, kCMVideoCodecType_AppleProRes422Proxy,
    ].map { Int($0) })

    nonisolated static func isVideo(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        guard !notVideo.contains(ext), let type = UTType(filenameExtension: ext) else { return false }
        return type.conforms(to: .movie)
    }

    /// What the service reports for the file: duration (0 when unknown) and whether the player takes it.
    struct Info: Sendable { let duration: Double; let playable: Bool }

    /// Nil when the service cannot read the file.
    nonisolated static func info(_ url: URL) async -> Info? {
        guard let hint = UTType(filenameExtension: url.pathExtension.lowercased())?.identifier else { return nil }
        let found = (try? await VolumeGate.shared.run(on: url, qos: .utility) { () -> Info? in
            guard let info = DecoderClient.mediaInfo(url, typeHint: hint) else { return nil }
            var playable = false
            if let v = info["video"] as? [String: Any], let codec = v["codec"] as? Int { playable = playableCodecs.contains(codec) }
            return Info(duration: (info["duration"] as? Double).flatMap { SafeNumber.whole($0) == nil ? nil : $0 } ?? 0, playable: playable)
        }) ?? nil
        return found
    }

    /// A frame of the video, upright (the phone's rotation applied), at most `maxPixels` on the long side.
    nonisolated static func poster(_ url: URL, maxPixels: Int) async -> NSImage? {
        guard let hint = UTType(filenameExtension: url.pathExtension.lowercased())?.identifier else { return nil }
        let image = (try? await VolumeGate.shared.run(on: url, qos: .utility) { DecoderClient.mediaPoster(url, typeHint: hint, maxPixels: maxPixels) }) ?? nil
        return image.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
    }

    /// "1:05" or "1:02:03".
    static func clock(_ seconds: Double) -> String {
        let total = SafeNumber.whole(seconds) ?? 0
        let h = total / 3600, m = total % 3600 / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

enum ImageFile {
    /// ImageIO can write a new orientation into these without decoding the pixels.
    private static let rotatable: Set<String> = ["public.jpeg", "public.heic", "public.heif", "public.png",
                                                 "public.tiff", "com.adobe.photoshop-image"]

    /// "height × width" for a picture whose orientation tag turns it on its side (5 to 8), in the
    /// form the details use; nil for one stored the way it is shown.
    nonisolated static func turnedDimensions(_ url: URL) -> String? {
        guard let p = DecoderClient.imageInfo(url),
              let orientation = p[kCGImagePropertyOrientation] as? Int, (5...8).contains(orientation),
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return "\(h) × \(w)"
    }

    nonisolated static func canRotate(_ url: URL) -> Bool {
        guard let p = DecoderClient.imageInfo(url), let type = p[DecoderClient.typeKey] as? String else { return false }
        return rotatable.contains(type) && (p[DecoderClient.countKey] as? Int) == 1
    }

    /// The largest picture decoded at all (16384 pixels on the long side, about 1 GB): beyond
    /// that a crafted or huge file would take the Mac's memory.
    static let largestDecode = 16384

    /// The picture upright (its orientation tag applied), at most `maxPixels` on its long side,
    /// decoded in the sandboxed decoder service (DESIGN.md). The image keeps the picture's real
    /// size in points, so actual size stays one pixel per point whatever was decoded. An animated
    /// picture shows its first frame (the service returns one bitmap).
    nonisolated static func decode(_ url: URL, maxPixels: Int) -> NSImage? {
        guard let r = DecoderClient.decodeImage(url, maxPixels: min(maxPixels, largestDecode)) else { return nil }
        let longest = max(r.width, r.height)
        let scale = longest > 0 ? CGFloat(longest) / CGFloat(max(r.image.width, r.image.height)) : 1
        return NSImage(cgImage: r.image, size: NSSize(width: (CGFloat(r.image.width) * scale).rounded(),
                                                     height: (CGFloat(r.image.height) * scale).rounded()))
    }

    /// The pictures of an animated file (a GIF; animated PNG, WebP and HEICS when the service finds them
    /// the same way) with their delays, sized like `decode`; nil for a still picture or a file over
    /// the service's limits (the first picture is shown then).
    nonisolated static func animation(_ url: URL, maxPixels: Int) -> ViewerAnimation? {
        guard let r = DecoderClient.decodeAnimation(url, maxPixels: min(maxPixels, largestDecode)),
              let first = r.frames.first else { return nil }
        let longest = max(r.width, r.height)
        let scale = longest > 0 ? CGFloat(longest) / CGFloat(max(first.width, first.height)) : 1
        let size = NSSize(width: (CGFloat(first.width) * scale).rounded(), height: (CGFloat(first.height) * scale).rounded())
        return ViewerAnimation(images: r.frames.map { NSImage(cgImage: $0, size: size) }, delays: r.delays)
    }

    /// A strip of thumbnails asks for many at once: they wait in the decoder client's async line
    /// (BAM-134), holding no thread, and a cell that scrolled away leaves it.
    static func queuedThumbnail(_ url: URL, size: Int) async -> NSImage? {
        guard case .image(let image, _, _)? = try? await DecoderClient.thumbnail(url, maxPixels: size) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    nonisolated static func thumbnail(_ url: URL, size: Int) -> NSImage? {
        guard let r = DecoderClient.decodeImage(url, maxPixels: size, fromImageAlways: false) else { return nil }
        return NSImage(cgImage: r.image, size: NSSize(width: r.image.width, height: r.image.height))
    }

    /// The backdrop: a small thumbnail blurred once here. A live SwiftUI blur over the whole
    /// window was redone on every step of a window resize and made the resize jerky.
    nonisolated static func blurred(_ image: NSImage) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let input = CIImage(cgImage: cg)
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(7, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: input.extent),
              let result = CIContext().createCGImage(output, from: input.extent) else { return nil }
        return NSImage(cgImage: result, size: NSSize(width: result.width, height: result.height))
    }

    /// EXIF orientation after a quarter turn. 1, 6, 3, 8 are the plain ones going clockwise;
    /// 2, 7, 4, 5 the mirrored ones in the same order.
    nonisolated static func turned(_ orientation: Int, clockwise: Bool) -> Int {
        let plain = [1, 6, 3, 8], mirrored = [2, 7, 4, 5]
        let ring = mirrored.contains(orientation) ? mirrored : plain
        let i = ring.firstIndex(of: orientation) ?? 0
        return ring[(i + (clockwise ? 1 : 3)) % 4]
    }

    /// Copies every extended attribute the turned copy does not have yet.
    nonisolated private static func copyAttributes(from source: URL, to target: URL) {
        let size = listxattr(source.path, nil, 0, XATTR_NOFOLLOW)
        guard size > 0 else { return }
        var names = [CChar](repeating: 0, count: size)
        guard listxattr(source.path, &names, size, XATTR_NOFOLLOW) == size else { return }
        for name in names.split(separator: 0).map({ String(decoding: $0.map { UInt8(bitPattern: $0) }, as: UTF8.self) }) {
            guard getxattr(target.path, name, nil, 0, 0, XATTR_NOFOLLOW) < 0 else { continue }
            let length = getxattr(source.path, name, nil, 0, 0, XATTR_NOFOLLOW)
            guard length >= 0 else { continue }
            var value = [UInt8](repeating: 0, count: length)
            guard getxattr(source.path, name, &value, length, 0, XATTR_NOFOLLOW) == length else { continue }
            setxattr(target.path, name, value, length, 0, XATTR_NOFOLLOW)
        }
    }

    enum Failure: LocalizedError {
        case unsupported
        var errorDescription: String? { String(localized: "This kind of picture cannot be rotated without re-saving it.") }
    }

    /// One rotation writes at a time: two at once would both read the old orientation, and the
    /// second would overwrite the first (or find its temporary file gone).
    private nonisolated static let rotating = NSLock()

    /// Writes the turned orientation into the file. The new file is written aside and swapped in,
    /// so a failure leaves the picture as it was.
    /// Returns what the file looks like after it (nil when the disk does not say).
    @discardableResult
    nonisolated static func rotate(_ given: URL, clockwise: Bool) throws -> FileStamp? {
        rotating.lock()
        defer { rotating.unlock() }
        // Through a link the file itself is turned (replacing the link would fail).
        let url = given.resolvingSymlinksInPath()
        let identity = FileIdentity(url)
        guard identity != nil, canRotate(url), let info = DecoderClient.imageInfo(url) else { throw Failure.unsupported }
        let now = (info[kCGImagePropertyOrientation] as? Int) ?? 1
        let next = turned(now, clockwise: clockwise)
        let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let temporary = folder.appendingPathComponent(url.lastPathComponent)
        // The sandboxed service turns the picture and writes it into this file through a handle.
        guard DecoderClient.rotateImage(url, to: temporary, orientation: next) else { throw Failure.unsupported }
        // The turned copy gets the original's extended attributes (quarantine, where it came
        // from, tags); replaceItemAt keeps only some of them.
        copyAttributes(from: url, to: temporary)
        // Renamed, moved or trashed while this was being written (rotations run off the main
        // thread): replaceItemAt would put the turned copy under the old name as a second file.
        guard FileIdentity(url) == identity else { throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: url.path]) }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
        return try? FileStamp.look(given).get()
    }
}

// MARK: - Window and keys

final class ViewerWindow: NSWindow, NSWindowDelegate {
    var model: ViewerModel?

    // Full screen: the empty toolbar would cover the header with a dark band, so it goes away
    // while the window fills the screen.
    func windowWillEnterFullScreen(_ notification: Notification) {
        MainActor.assumeIsolated { toolbar?.isVisible = false; model?.fullScreen = true }
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        MainActor.assumeIsolated { model?.fullScreen = false }
    }

    // The toolbar comes back only once the window is out of full screen: after
    // windowWillExitFullScreen macOS puts back the visibility the toolbar had when full screen
    // began (hidden). Shown any earlier, it stayed hidden, the title bar stayed 32 pt tall and
    // the window buttons sat 10 pt above the header's centre (David, 2026-12-06, macOS 27.2).
    func windowDidExitFullScreen(_ notification: Notification) {
        MainActor.assumeIsolated { toolbar?.isVisible = true; model?.fullScreen = false }
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        MainActor.assumeIsolated { toolbar?.isVisible = true; model?.fullScreen = false }
    }

    /// The Picture menu works on the viewer in front.
    func windowDidBecomeKey(_ notification: Notification) {
        MainActor.assumeIsolated { ViewerFocus.shared.model = model }
    }

    func windowDidResignKey(_ notification: Notification) {
        MainActor.assumeIsolated { if ViewerFocus.shared.model === model { ViewerFocus.shared.model = nil } }
    }

    /// Edit > Undo in the viewer undoes in the browser, where trash, move and rotate were registered.
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        MainActor.assumeIsolated { FileUndo.current }
    }

    /// The viewer's ⌘ keys. The window sees them before the menu bar, where the browser's own
    /// items with the same keys (⌘I Get Info, ⌘⌫ Move to Trash, ⌘L, ⌘R...) come first and would
    /// take them even while disabled. So the key goes to the Picture menu first: macOS adapts its
    /// shortcuts to the keyboard layout (⌘1 and ⌘+ apart, see DigitShortcuts),
    /// and asking the menu keeps the keys and what the menu shows the same.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if MainActor.assumeIsolated({ command(event) }) { return true }
        // ⌥⌘⌫ must not reach File > Delete Permanently…, which works on the browser's selection:
        // with the viewer in front that is not the picture on screen.
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags == [.command, .option], event.keyCode == 51 || event.keyCode == 117 { return true }
        return super.performKeyEquivalent(with: event)
    }

    @MainActor private var pictureMenu: NSMenu? {
        NSApp.mainMenu?.items.first { $0.title == String(localized: "Picture") }?.submenu
    }

    @MainActor private func command(_ event: NSEvent) -> Bool {
        guard let model, attachedSheet == nil, !(firstResponder is NSText) else { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard flags == .command || flags == [.command, .shift] else { return false }
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if key == "w" { close(); return true }
        // The View menu has the same keys. AppKit gives a key to one item only, so the menu is not asked.
        if flags == .command {
            switch key {
            case "+", "=": model.command(.zoomIn); return true
            case "-": model.command(.zoomOut); return true
            case "0": model.command(.fit); return true
            case "1": model.command(.actual); return true
            default: break
            }
        }
        if let menu = pictureMenu {
            if menu.performKeyEquivalent(with: event) { return true }
            // Extra keys the menu does not show.
            switch key {
            case "=": model.command(.zoomIn)
            default:
                guard event.keyCode == 117 else { return false }   // ⌘⌦
                model.trash()
            }
            return true
        }
        // No Picture menu (should not happen): the keys by character.
        switch key {
        case "+", "=": model.command(.zoomIn)
        case "-": model.command(.zoomOut)
        case "0": model.command(.fit)
        case "1": model.command(.actual)
        case "r": if model.rotatable { model.rotate(clockwise: true) }
        case "l": if model.rotatable { model.rotate(clockwise: false) }
        case "i": model.showInfo.toggle()
        default:
            guard event.keyCode == 51 || event.keyCode == 117 else { return false }
            model.trash()
        }
        return true
    }

    /// Keys without ⌘ reach the window only when nothing in it took them: with Full Keyboard
    /// Access a focused button gets Space, and a name being typed gets every key.
    override func keyDown(with event: NSEvent) {
        if MainActor.assumeIsolated({ handle(event) }) { return }
        super.keyDown(with: event)
    }

    // The same keys when they arrive as commands from the text system.
    override func moveLeft(_ sender: Any?) { MainActor.assumeIsolated { model?.step(-1) } }
    override func moveUp(_ sender: Any?) { MainActor.assumeIsolated { model?.step(-1) } }
    override func moveRight(_ sender: Any?) { MainActor.assumeIsolated { model?.step(1) } }
    override func moveDown(_ sender: Any?) { MainActor.assumeIsolated { model?.step(1) } }
    override func cancelOperation(_ sender: Any?) {
        MainActor.assumeIsolated { leave() }
    }

    @MainActor private func leave() {
        // Esc in the name field reaches the window too, sometimes after the field has already
        // ended the rename: then it only ends the rename.
        if let model, model.renaming || Date().timeIntervalSince(model.renameEnded) < 0.3 {
            model.renaming = false
            makeFirstResponder(contentView)
            return
        }
        // Esc leaves full screen first, then closes.
        if styleMask.contains(.fullScreen) { toggleFullScreen(nil) } else { close() }
    }

    @MainActor private func handle(_ event: NSEvent) -> Bool {
        guard let model, attachedSheet == nil, !(firstResponder is NSText) else { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard flags.isEmpty || flags == .shift else { return false }
        switch event.keyCode {
        case 123, 126, 116: model.step(-1)          // ←, ↑, Page Up
        case 124, 125, 121, 49: model.step(1)       // →, ↓, Page Down, Space
        case 115: model.go(to: 0)                   // Home
        case 119: model.go(to: model.urls.count - 1) // End
        case 53: leave()                            // Esc
        case 120, 36, 76:                           // F2, Return, Enter: rename, as in the browser
            if model.current != nil { model.renaming = true }
        default: return false
        }
        return true
    }
}

// MARK: - Views

private struct ViewerView: View {
    @ObservedObject var model: ViewerModel
    @ObservedObject private var settings = Settings.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var headerWidth: CGFloat = 0

    /// Where the header starts. In a window: 98 pt, 19 pt after the zoom button (which ends at
    /// 79 pt), where AppKit puts the first item of its own toolbar on macOS 27 (David,
    /// 2026-12-06: at 86 pt the header sat too close to the window buttons).
    private var leadingInset: CGFloat { model.fullScreen ? 12 : 98 }

    var body: some View {
        // The thumbnails run the full width of the window, under the picture and the info.
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ZStack {
                    if !settings.viewerGlass { Color.black }
                    if model.video, model.videoPlayable == true, let url = model.current {
                        PlayerCanvas(url: url, player: model.player).accessibilityLabel(url.lastPathComponent)
                    } else if let image = model.image {
                        ImageCanvas(image: image, animation: reduceMotion ? nil : model.animation, zoom: model.zoom, glass: settings.viewerGlass,
                                    name: model.current?.lastPathComponent ?? "",
                                    step: { model.step($0) }, zoomedIn: { model.wantFullSize() })
                    } else if model.failed {
                        Text("This picture cannot be shown.").foregroundStyle(.secondary)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                    if model.video, model.videoPlayable == false, let url = model.current {
                        VStack(spacing: 8) {
                            Text("This video cannot be played here.")
                            Button("Open in Default App") { NSWorkspace.shared.open(url) }
                        }
                        .padding(14)
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14))
                    }
                    if let message = model.message {
                        VStack {
                            Spacer()
                            Text(message)
                                .padding(.horizontal, 14).padding(.vertical, 7)
                                .glassEffect(.regular, in: Capsule())
                                .padding(.bottom, 12)
                        }
                    }
                }
                // Without it the info moves to the middle while only the loading sign is shown.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if model.showInfo {
                    // No box of its own (David, 2026-12-06: the dark column looked like a foreign
                    // frame). The backdrop's dimming keeps white text readable even over a pure
                    // white picture: the brightest backdrop is a mid grey.
                    InfoPanel(model: model).frame(width: 260)
                }
            }
            if model.showStrip, model.urls.count > 1 {
                ThumbnailStrip(model: model)
            }
        }
        .background(WindowTitle(title: model.current?.lastPathComponent ?? ""))
        // Frosted glass behind the whole window, header included; off in Settings for a plain window.
        .background { backdrop.ignoresSafeArea() }
        // The header is part of the content, in the row of the window buttons (an empty toolbar
        // gives the title bar its height). A SwiftUI toolbar bridged into the window gave every
        // button in an item the first button's tooltip and VoiceOver name.
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                GlassEffectContainer(spacing: HeaderBar<EmptyView>.gap) {
                    HStack(spacing: HeaderBar<EmptyView>.gap) {
                        ViewerNavigation(model: model)
                        ViewerActions(folded: headerFolded, model: model)
                    }
                }
                .padding(.leading, leadingInset)
                .padding(.trailing, 12)
                .frame(height: 52)
            }
            // Empty header spots act as the title bar: double click (Fill / Zoom / Minimize), drag.
            .background(TitleBarClicks())
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { headerWidth = $0 }
        }
        .ignoresSafeArea(.container, edges: .top)
    }

    /// How many capsules fold into the ≡ menu, by plain arithmetic over the fixed slot widths
    /// (as in the browser header: measuring variants on every resize step stutters). Without
    /// this a narrow window pushed the header over the window buttons (David, 2026-12-06).
    private var headerFolded: Int {
        guard headerWidth > 0 else { return 0 }
        let slot = HeaderIconButtonStyle.slot, gap = HeaderBar<EmptyView>.gap
        func capsule(_ n: Int) -> CGFloat { gap + CGFloat(n) * slot + 8 }
        let edges: CGFloat = leadingInset + 12
        // Back / forward, and the count with a name of readable length (about 100 pt).
        let base = edges + capsule(2) - gap + gap + 170
        // Capsules in folding order: rotate, move and trash, thumbnails and info, zoom.
        let groups = [capsule(2), capsule(2), capsule(2), capsule(4)]
        for folded in 0...ViewerActions.foldable {
            let shown = groups[folded...].reduce(0, +)
            let menu = folded > 0 ? capsule(1) : 0
            if base + shown + menu <= headerWidth { return folded }
        }
        return ViewerActions.foldable
    }

    /// The picture's own colours, blurred and darkened, fill the window and the screen (David
    /// 2026-12-06: the same in a window and in full screen, where a frosted desktop has nothing
    /// to show). With the setting off: plain black.
    @ViewBuilder private var backdrop: some View {
        if !settings.viewerGlass {
            Color.black
        } else {
            ZStack {
                Color.black
                if let picture = model.backdrop {
                    Image(nsImage: picture)
                        .resizable()
                        .interpolation(.medium)
                        .scaledToFill()
                        .opacity(0.7)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: model.backdrop)
                }
                Color.black.opacity(0.45)
            }
            .clipped()
            .allowsHitTesting(false)
        }
    }
}

/// Previous, next and which picture this is, beside the window buttons.
private struct ViewerNavigation: View {
    @ObservedObject var model: ViewerModel

    var body: some View {
        HStack(spacing: HeaderBar<EmptyView>.gap) {
            HStack(spacing: 0) {
                Button { model.step(-1) } label: { ViewerIcon("chevron.left", "Previous picture") }
                    .help("Previous picture").disabled(model.index == 0)
                Button { model.step(1) } label: { ViewerIcon("chevron.right", "Next picture") }
                    .help("Next picture").disabled(model.index >= model.urls.count - 1)
            }
            .buttonStyle(HeaderIconButtonStyle())
            .headerCapsule()
            // The capsule is as wide as the name (David, 2026-12-06: a full-width bar for a short
            // name looked empty). A name longer than the room left before the tools is cut in the
            // middle; the count stays whole. While renaming, the field takes all the room.
            HStack(spacing: 8) {
                Text(verbatim: "\(model.index + 1) / \(model.urls.count)").monospacedDigit().foregroundStyle(.secondary)
                    .fixedSize()
                    .accessibilityLabel(String(localized: "Picture \(model.index + 1) of \(model.urls.count)"))
                NameField(model: model)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: model.renaming ? .infinity : nil, alignment: .leading)
            .headerCapsule()
            .layoutPriority(1)
            Spacer(minLength: 0)
        }
    }
}

/// The picture's name; a click makes the name (not the extension) editable, Return renames,
/// Esc or clicking elsewhere leaves it as it was.
private struct NameField: View {
    @ObservedObject var model: ViewerModel
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        let url = model.current
        let ext = url?.pathExtension ?? ""
        if model.renaming, let url {
            HStack(spacing: 0) {
                TextField("", text: $text)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit { model.rename(to: text); model.renaming = false }
                    .onExitCommand { model.renaming = false }
                    .onChange(of: focused) { _, now in if !now { model.renaming = false } }
                    .accessibilityLabel("Name")
                if !ext.isEmpty { Text(".\(ext)").foregroundStyle(.secondary).fixedSize() }
            }
            .onAppear {
                text = url.deletingPathExtension().lastPathComponent
                focused = true
            }
        } else {
            Button { if url != nil { model.renaming = true } } label: {
                Text(url?.lastPathComponent ?? "")
                    .lineLimit(1).truncationMode(.middle)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Click to rename")
            // A hint says what happens, not which gesture does it.
            .accessibilityHint("Renames the picture")
        }
    }
}

/// Zoom, rotate, move, trash and what is shown, at the right of the header.
private struct ViewerActions: View {
    /// How many capsules have gone into the ≡ menu: rotate first, then move and trash, then
    /// thumbnails and info, then zoom (David, 2026-12-06: in a narrow window the controls fold
    /// into a menu in the right corner, like the browser header).
    var folded = 0
    @ObservedObject var model: ViewerModel
    @ObservedObject private var favorites = FavoritesStore.shared

    static let foldable = 4

    var body: some View {
        HStack(spacing: HeaderBar<EmptyView>.gap) {
            if folded < 4 {
                HStack(spacing: 0) {
                    Button { model.command(.zoomOut) } label: { ViewerIcon("minus.magnifyingglass", "Zoom Out") }.help("Zoom Out")
                    Button { model.command(.fit) } label: { ViewerIcon("arrow.up.left.and.down.right.magnifyingglass", "Zoom to Fit") }.help("Zoom to Fit")
                    Button { model.command(.actual) } label: {
                        Text("1:1").font(.system(size: HeaderBar<EmptyView>.iconSize - 1).monospacedDigit())
                            .accessibilityLabel("Actual Size")
                    }.help("Actual Size")
                    Button { model.command(.zoomIn) } label: { ViewerIcon("plus.magnifyingglass", "Zoom In") }.help("Zoom In")
                }
                .headerCapsule()
            }
            if folded < 1 {
                HStack(spacing: 0) {
                    Button { model.rotate(clockwise: false) } label: { ViewerIcon("rotate.left", "Rotate Left") }
                        .help(model.rotatable ? String(localized: "Rotate Left") : String(localized: "This kind of picture cannot be rotated without re-saving it."))
                        .disabled(!model.rotatable)
                    Button { model.rotate(clockwise: true) } label: { ViewerIcon("rotate.right", "Rotate Right") }
                        .help(model.rotatable ? String(localized: "Rotate Right") : String(localized: "This kind of picture cannot be rotated without re-saving it."))
                        .disabled(!model.rotatable)
                }
                .headerCapsule()
            }
            if folded < 2 {
                HStack(spacing: 0) {
                    HeaderIcon {
                        Menu { moveItems } label: { ViewerIcon("folder", "Move to Folder") }
                            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                    }
                    .help("Move to Folder")
                    Button { model.trash() } label: { ViewerIcon("trash", "Move to Trash") }.help("Move to Trash")
                }
                .headerCapsule()
            }
            if folded < 3 {
                HStack(spacing: 0) {
                    // The name says what a click does: "Hide" while the thing is shown.
                    Button { model.showStrip.toggle() } label: { ViewerIcon("rectangle.bottomthird.inset.filled", model.stripTitle) }
                        .buttonStyle(HeaderIconButtonStyle(selected: model.showStrip)).help(model.stripTitle)
                    Button { model.showInfo.toggle() } label: { ViewerIcon("info.circle", model.infoTitle) }
                        .buttonStyle(HeaderIconButtonStyle(selected: model.showInfo)).help(model.infoTitle)
                }
                .headerCapsule()
            }
            if folded > 0 {
                HeaderIcon {
                    Menu { foldedItems } label: { ViewerIcon("line.3.horizontal", "More") }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                }
                .help("More")
                .headerCapsule()
            }
        }
        .buttonStyle(HeaderIconButtonStyle())
    }

    @ViewBuilder private var moveItems: some View {
        ForEach(favorites.items) { favorite in
            Button(favorite.name) { model.move(to: favorite.url) }
        }
        Divider()
        Button("Choose Folder…") { model.chooseFolderAndMove() }
    }

    /// What the hidden capsules did, in their order in the header.
    @ViewBuilder private var foldedItems: some View {
        if folded >= 4 {
            Button { model.command(.zoomIn) } label: { Label("Zoom In", systemImage: "plus.magnifyingglass") }
            Button { model.command(.zoomOut) } label: { Label("Zoom Out", systemImage: "minus.magnifyingglass") }
            Button { model.command(.fit) } label: { Label("Zoom to Fit", systemImage: "arrow.up.left.and.down.right.magnifyingglass") }
            Button { model.command(.actual) } label: { Label("Actual Size", systemImage: "1.magnifyingglass") }
            Divider()
        }
        if folded >= 1 {
            Button { model.rotate(clockwise: false) } label: { Label("Rotate Left", systemImage: "rotate.left") }
                .disabled(!model.rotatable)
            Button { model.rotate(clockwise: true) } label: { Label("Rotate Right", systemImage: "rotate.right") }
                .disabled(!model.rotatable)
        }
        if folded >= 2 {
            Divider()
            Menu { moveItems } label: { Label("Move to Folder", systemImage: "folder") }
            Button { model.trash() } label: { Label("Move to Trash", systemImage: "trash") }
        }
        if folded >= 3 {
            Divider()
            Button { model.showStrip.toggle() } label: { Label(model.stripTitle, systemImage: "rectangle.bottomthird.inset.filled") }
                .disabled(model.urls.count < 2)
            Button { model.showInfo.toggle() } label: { Label(model.infoTitle, systemImage: "info.circle") }
        }
    }
}

/// A header icon with its own name for VoiceOver.
private struct ViewerIcon: View {
    let name: String
    let label: LocalizedStringKey
    init(_ name: String, _ label: LocalizedStringKey) { self.name = name; self.label = label }
    var body: some View {
        Label(label, systemImage: name)
            .labelStyle(.iconOnly)
            .font(.system(size: HeaderBar<EmptyView>.iconSize, weight: .regular))
    }
}

private struct ThumbnailStrip: View {
    @ObservedObject var model: ViewerModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 6) {
                    ForEach(Array(model.urls.enumerated()), id: \.element) { i, url in
                        Button { model.go(to: i) } label: { Thumb(model: model, url: url, selected: i == model.index) }
                            .buttonStyle(.plain)
                            .id(url)
                            .accessibilityLabel(url.lastPathComponent)
                            .accessibilityAddTraits(i == model.index ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
            }
            .frame(height: 80)
            .onChange(of: model.index, initial: true) {
                guard let url = model.current else { return }
                if reduceMotion { proxy.scrollTo(url, anchor: .center) } else { withAnimation { proxy.scrollTo(url, anchor: .center) } }
            }
        }
    }

    private struct Thumb: View {
        @ObservedObject var model: ViewerModel
        let url: URL
        let selected: Bool
        @State private var image: NSImage?
        @State private var length: Double?

        var body: some View {
            ZStack {
                if let image {
                    Image(nsImage: image).resizable().scaledToFill()
                } else {
                    Color(white: 0.15)
                }
                if VideoFile.isVideo(url) {
                    // As in a phone's gallery: a play mark, and the length in the corner.
                    Image(systemName: "play.fill").font(.system(size: 14)).foregroundStyle(.white).shadow(radius: 2)
                    if let length {
                        VStack {
                            Spacer()
                            HStack {
                                Spacer()
                                Text(VideoFile.clock(length))
                                    .font(.system(size: 9, weight: .medium).monospacedDigit())
                                    .foregroundStyle(.white).shadow(radius: 2)
                            }
                        }
                        .padding(3)
                    }
                }
            }
            .frame(width: 64, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(selected ? Color.accentColor : .clear, lineWidth: 2))
            .task(id: "\(url.path)#\(model.revisions[url] ?? 0)") {
                if let seen = model.durations.object(forKey: url as NSURL) { length = seen.doubleValue }
                if let cached = model.thumbnails.object(forKey: url as NSURL) { image = cached; return }
                let made: NSImage?
                if VideoFile.isVideo(url) {
                    made = await VideoFile.poster(url, maxPixels: 128)
                    if let seconds = await VideoFile.info(url)?.duration, seconds > 0 {
                        model.durations.setObject(NSNumber(value: seconds), forKey: url as NSURL)
                        length = seconds
                    }
                } else {
                    made = await ImageFile.queuedThumbnail(url, size: 128)
                }
                // A thumbnail made before a rotation must not replace the new one.
                guard !Task.isCancelled, let made else { return }
                model.thumbnails.setObject(made, forKey: url as NSURL)
                image = made
            }
        }
    }
}

private struct InfoPanel: View {
    @ObservedObject var model: ViewerModel
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let url = model.current {
                    Text(url.lastPathComponent).font(.headline).lineLimit(3).textSelection(.enabled)
                    if let size = model.fileSize { row(String(localized: "Size"), Format.size.string(fromByteCount: size)) }
                    if let d = model.fileModified { row(String(localized: "Modified"), Format.date.string(from: d)) }
                    row(String(localized: "Where"), (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                }
                if let details = model.details {
                    Divider()
                    ForEach(details.rows, id: \.self) { r in
                        if let link = r.link {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(r.label).font(.caption).foregroundStyle(labelStyle)
                                Link(r.value, destination: link)
                            }
                        } else {
                            row(r.label, r.value)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
        }
        .scrollContentBackground(.hidden)
    }

    /// Labels a step lighter than the values; full white with Increase Contrast.
    private var labelStyle: Color { contrast == .increased ? .white : .white.opacity(0.78) }

    private func row(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption).foregroundStyle(labelStyle)
            Text(value).textSelection(.enabled)
        }
    }
}

/// Keeps the window's title (Window menu, Mission Control) on the picture's name.
private struct WindowTitle: NSViewRepresentable {
    let title: String
    final class PassThrough: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> NSView { PassThrough() }
    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { view.window?.title = title }
    }
}

// MARK: - Canvas

/// The picture in a scroll view: pinch or ⌘+/⌘− to zoom, drag to move, double-click to switch
/// between fitting the window and actual size. While fitting, resizing the window refits.
private struct ImageCanvas: NSViewRepresentable {
    let image: NSImage
    let animation: ViewerAnimation?
    let zoom: ViewerModel.ZoomCommand
    let glass: Bool
    let name: String
    let step: (Int) -> Void
    /// Zoomed past the fitted size: the full-size picture is wanted.
    let zoomedIn: () -> Void

    func makeNSView(context: Context) -> CanvasScrollView {
        let scroll = CanvasScrollView()
        scroll.contentView = CenteringClipView()
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = true
        scroll.backgroundColor = .black
        scroll.allowsMagnification = true
        scroll.minMagnification = 0.02
        scroll.maxMagnification = 32
        let view = PictureView()
        view.imageScaling = .scaleAxesIndependently
        view.animates = true
        view.onDoubleClick = { [weak scroll] in scroll?.toggleFit() }
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: CanvasScrollView, context: Context) {
        scroll.onStep = step
        scroll.onZoomedIn = zoomedIn
        scroll.drawsBackground = !glass
        scroll.contentView.drawsBackground = !glass
        guard let view = scroll.documentView as? PictureView else { return }
        if view.still !== image {
            view.still = image
            if !view.isPlaying { view.image = image }
            view.setAccessibilityLabel(name)
            // Actual size = one picture pixel per point, as Preview shows it. The image's size is
            // the picture's own pixel size even when a smaller copy was decoded.
            if view.frame.size != image.size { view.frame = NSRect(origin: .zero, size: image.size) }
        }
        view.play(animation)
        if scroll.lastSerial != zoom.serial {
            scroll.lastSerial = zoom.serial
            DispatchQueue.main.async { scroll.apply(zoom.kind) }
        }
    }
}

final class CanvasScrollView: NSScrollView {
    var lastSerial = -1
    private(set) var fitting = true
    /// -1 previous picture, +1 next: a sideways swipe when the picture has no room to scroll sideways.
    var onStep: ((Int) -> Void)?
    var onZoomedIn: (() -> Void)?
    private var swipeX: CGFloat = 0
    private var swipeUsed = false

    /// True when the whole width of the picture is on screen, so a sideways swipe has nothing to scroll.
    private var fitsSideways: Bool {
        guard let doc = documentView else { return true }
        return doc.frame.width * magnification <= contentView.frame.width + 1
    }

    override func scrollWheel(with event: NSEvent) {
        // Two fingers sideways on the trackpad: next or previous picture, once per swipe.
        if event.hasPreciseScrollingDeltas, fitsSideways, abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) || swipeX != 0 {
            if event.phase == .began { swipeX = 0; swipeUsed = false }
            swipeX += event.scrollingDeltaX
            if !swipeUsed, abs(swipeX) > 60 {
                swipeUsed = true
                onStep?(swipeX > 0 ? -1 : 1)
            }
            if event.phase == .ended || event.phase == .cancelled { swipeX = 0 }
            return
        }
        // Momentum after a swipe that already stepped is dropped too.
        if !event.momentumPhase.isEmpty, swipeUsed { if event.momentumPhase == .ended { swipeUsed = false }; return }
        super.scrollWheel(with: event)
    }

    /// Three-finger swipes, when the trackpad is set up for them.
    override func swipe(with event: NSEvent) {
        if event.deltaX > 0 { onStep?(-1) } else if event.deltaX < 0 { onStep?(1) }
    }

    var fitMagnification: CGFloat {
        guard let doc = documentView, doc.frame.width > 0, doc.frame.height > 0 else { return 1 }
        let area = contentView.frame.size
        // Fit, but never blow a small picture up past actual size.
        return min(area.width / doc.frame.width, area.height / doc.frame.height, 1)
    }

    @MainActor func apply(_ kind: ViewerModel.ZoomCommand.Kind) {
        switch kind {
        case .fit: fitting = true; magnification = fitMagnification
        case .actual: fitting = false; setMagnification(1, centeredAt: centre)
        case .zoomIn: fitting = false; setMagnification(min(magnification * 1.25, maxMagnification), centeredAt: centre)
        case .zoomOut: fitting = false; setMagnification(max(magnification / 1.25, minMagnification), centeredAt: centre)
        }
        checkZoom()
    }

    /// Past the fitted size the screen-sized copy would look soft: ask for the full picture.
    @MainActor private func checkZoom() {
        if !fitting, magnification > fitMagnification * 1.01 { onZoomedIn?() }
    }

    @MainActor func toggleFit() { apply(fitting ? .actual : .fit) }

    private var centre: NSPoint { NSPoint(x: contentView.bounds.midX, y: contentView.bounds.midY) }

    override func magnify(with event: NSEvent) {
        fitting = false
        super.magnify(with: event)
        MainActor.assumeIsolated { checkZoom() }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if fitting { magnification = fitMagnification }
    }
}

/// Keeps a picture smaller than the window in its middle.
final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let doc = documentView else { return rect }
        if rect.width > doc.frame.width { rect.origin.x = (doc.frame.width - rect.width) / 2 }
        if rect.height > doc.frame.height { rect.origin.y = (doc.frame.height - rect.height) / 2 }
        return rect
    }
}

/// The picture itself: a drag moves it, a double click switches fit and actual size.
final class PictureView: NSImageView {
    var onDoubleClick: (() -> Void)?
    private var dragStart: NSPoint?
    /// The picture as decoded; shown whenever no animation runs.
    var still: NSImage?
    private var playing: ViewerAnimation?
    private var timer: Timer?
    private var frame_ = 0
    var isPlaying: Bool { playing != nil }

    /// Shows the pictures of `animation` one after another, each for its delay, looping; nil
    /// stops and shows the still picture again. Paused while the view is not in a window.
    func play(_ animation: ViewerAnimation?) {
        if let animation, animation.images.count > 1, animation.images.count == animation.delays.count {
            if playing?.images.first === animation.images.first { return }
            playing = animation
            frame_ = 0
            show()
        } else if playing != nil {
            playing = nil
            timer?.invalidate(); timer = nil
            image = still
        }
    }

    private func show() {
        timer?.invalidate(); timer = nil
        guard let playing, window != nil else { return }
        image = playing.images[frame_]
        let delay = playing.delays[frame_]
        frame_ = (frame_ + 1) % playing.images.count
        let t = Timer(timeInterval: delay, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.show() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if playing != nil { show() } else { timer?.invalidate(); timer = nil }
    }


    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onDoubleClick?(); return }
        dragStart = event.locationInWindow
        NSCursor.closedHand.push()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart, let clip = enclosingScrollView?.contentView else { return }
        let now = event.locationInWindow
        let scale = enclosingScrollView?.magnification ?? 1
        var origin = clip.bounds.origin
        origin.x -= (now.x - start.x) / scale
        origin.y -= (now.y - start.y) / scale
        clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size)).origin)
        enclosingScrollView?.reflectScrolledClipView(clip)
        dragStart = now
    }

    override func mouseUp(with event: NSEvent) {
        if dragStart != nil { NSCursor.pop() }
        dragStart = nil
    }
}

// MARK: - Picture menu

/// The viewer's commands in the menu bar, so they can be found and used without the toolbar
/// (Apple's guidelines: every command in a menu). Dimmed unless a viewer is in front. The keys
/// are handled by ViewerWindow first; here they are shown.
struct PictureCommands: Commands {
    @ObservedObject private var focus = ViewerFocus.shared

    var body: some Commands {
        CommandMenu("Picture") {
            PictureMenu(model: focus.model)
        }
    }
}

private struct PictureMenu: View {
    let model: ViewerModel?

    var body: some View {
        if let model {
            Items(model: model)
        } else {
            // The same items, dimmed: the menu keeps its shape with no viewer in front.
            // Without their keys: SwiftUI leaves a key that two items share to one of them, and these dimmed
            // items took ⌘1, ⌘+, ⌘- and ⌘R from the View menu.
            Group {
                Button("Previous Picture") {}
                Button("Next Picture") {}
                Divider()
                Button("Zoom In") {}
                Button("Zoom Out") {}
                Button("Zoom to Fit") {}
                Button("Actual Size") {}
                Divider()
                Button("Rotate Left") {}
                Button("Rotate Right") {}
                Divider()
                Button("Rename…") {}
                Button("Move to Folder…") {}
                Button("Move to Trash") {}
                Divider()
                Button("Show Info") {}
                Button("Show Thumbnails") {}
            }
            .disabled(true)
            Divider()
            BackgroundMenu()
        }
    }

    /// Background > Picture Colours / Black. The setting is Bamboo's, not one viewer's, so the
    /// menu works with no viewer in front too, and an open viewer follows at once.
    private struct BackgroundMenu: View {
        @ObservedObject private var settings = Settings.shared

        var body: some View {
            Menu("Background") {
                Picker("Background", selection: $settings.viewerGlass) {
                    Text("Picture Colours").tag(true)
                    Text("Black").tag(false)
                }
                .pickerStyle(.inline)
            }
        }
    }

    private struct Items: View {
        @ObservedObject var model: ViewerModel
        @ObservedObject private var keys = DigitShortcuts.shared

        var body: some View {
            Button("Previous Picture") { model.step(-1) }.disabled(model.index <= 0)
            Button("Next Picture") { model.step(1) }.disabled(model.index >= model.urls.count - 1)
            Divider()
            Button("Zoom In") { model.command(.zoomIn) }.keyboardShortcut(keys.bigger)
            Button("Zoom Out") { model.command(.zoomOut) }.keyboardShortcut("-")
            Button("Zoom to Fit") { model.command(.fit) }.keyboardShortcut(DigitShortcuts.zero)
            Button("Actual Size") { model.command(.actual) }.keyboardShortcut(DigitShortcuts.one)
            Divider()
            Button("Rotate Left") { model.rotate(clockwise: false) }.keyboardShortcut("l").disabled(!model.rotatable)
            Button("Rotate Right") { model.rotate(clockwise: true) }.keyboardShortcut("r").disabled(!model.rotatable)
            Divider()
            Button("Rename…") { model.renaming = true }.disabled(model.current == nil)
            Button("Move to Folder…") { model.chooseFolderAndMove() }.disabled(model.current == nil)
            Button("Move to Trash") { model.trash() }.keyboardShortcut(.delete, modifiers: .command)
                .disabled(model.current == nil)
            Divider()
            // "Hide" while shown, as the View menu does, instead of a tick beside "Show".
            Button(model.infoTitle) { model.showInfo.toggle() }.keyboardShortcut("i")
            Button(model.stripTitle) { model.showStrip.toggle() }.disabled(model.urls.count < 2)
            Divider()
            BackgroundMenu()
        }
    }
}

// MARK: - Video

/// The player of a video: AVKit's inline controls, paused on arrival and muted until the person
/// unmutes (BAM-51: stepping through a folder must not blast sound or start films by itself).
/// The model owns the one player of the window, so an unmuted viewer stays unmuted for the next videos.
private struct PlayerCanvas: NSViewRepresentable {
    let url: URL
    let player: AVPlayer

    final class Coordinator {
        var url: URL?
        var player: AVPlayer?
    }

    /// Keys stay with the window (←, →, Space step through the folder); the controls work with the mouse.
    final class KeylessPlayerView: AVPlayerView {
        override var acceptsFirstResponder: Bool { false }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = KeylessPlayerView()
        view.player = player
        context.coordinator.player = player
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = false
        view.videoGravity = .resizeAspect
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        let coordinator = context.coordinator
        guard coordinator.url != url else { return }
        coordinator.url = url
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: Coordinator) {
        coordinator.player?.pause()
        coordinator.player?.replaceCurrentItem(with: nil)
    }
}
