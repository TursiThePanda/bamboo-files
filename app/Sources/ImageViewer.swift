import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// The built-in image viewer (David 2026-12-06): one window that steps through the pictures of a
/// folder in the order the tab shows them. Return on a picture opens it; a double click still
/// opens the default app.
///
/// Rotating writes the turn into the file. JPEG, HEIC, PNG, TIFF and PSD keep the pixels and only
/// get a new orientation tag (CGImageDestinationCopyImageSource), so nothing is re-compressed.
/// Formats ImageIO cannot do that for (RAW, WebP, GIF, BMP) are not rotated.
@MainActor
enum ImageViewer {
    private static var window: ViewerWindow?
    private static var model: ViewerModel?

    static func isImage(_ item: FileItem) -> Bool {
        guard item.url.isFileURL, !item.isDirectory,
              let type = UTType(filenameExtension: item.url.pathExtension) else { return false }
        return type.conforms(to: .image) && !type.conforms(to: .pdf)
    }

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

    /// Double-click or Return on a picture: the viewer, the system's default app or the app chosen in Settings.
    static func openPicture(_ item: FileItem, among items: [FileItem]) {
        let choice = Settings.shared.imageApp
        if choice == "bamboo" { open(item, among: items); return }
        if choice != "system", FileManager.default.fileExists(atPath: choice) {
            NSWorkspace.shared.open([item.url], withApplicationAt: URL(fileURLWithPath: choice), configuration: NSWorkspace.OpenConfiguration())
            return
        }
        NSWorkspace.shared.open(item.url)
    }

    /// Apps that open JPEG pictures, for the choice in Settings.
    static var pictureApps: [URL] {
        let own = Bundle.main.bundleURL.standardizedFileURL
        var seen = Set<String>()
        return NSWorkspace.shared.urlsForApplications(toOpen: .jpeg)
            .filter { $0.standardizedFileURL != own && seen.insert($0.lastPathComponent).inserted }
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    static var systemPictureApp: String {
        NSWorkspace.shared.urlForApplication(toOpen: .jpeg)?.displayName ?? "Preview"
    }

    /// Opens `item` with the other pictures of `items` (the tab's list, in its order) to step through.
    static func open(_ item: FileItem, among items: [FileItem]) {
        let urls = items.filter(isImage).map(\.url)
        let start = urls.firstIndex(of: item.url) ?? 0
        let model = ViewerModel(urls: urls.isEmpty ? [item.url] : urls, index: start)
        if let window {
            self.model = model
            window.model = model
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
        let token = ObserverToken()
        token.value = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
            MainActor.assumeIsolated { window = nil; self.model = nil }
            if let value = token.value { NotificationCenter.default.removeObserver(value) }
            token.value = nil
        }
        w.makeKeyAndOrderFront(nil)
    }
}

// MARK: - Model

@MainActor
final class ViewerModel: ObservableObject {
    @Published private(set) var urls: [URL]
    @Published private(set) var index: Int
    @Published private(set) var image: NSImage?
    /// A small copy of the picture, blurred behind it in full screen (there is no desktop to frost).
    @Published private(set) var backdrop: NSImage?
    @Published var fullScreen = false
    @Published private(set) var details: DetailGroup?
    @Published private(set) var failed = false
    @Published var message: String?
    @Published var showInfo = UserDefaults.standard.bool(forKey: "viewerShowInfo") {
        didSet { UserDefaults.standard.set(showInfo, forKey: "viewerShowInfo") }
    }
    @Published var showStrip = UserDefaults.standard.object(forKey: "viewerShowStrip") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showStrip, forKey: "viewerShowStrip") }
    }
    /// Commands for the canvas (fit, actual size, zoom); the counter makes each one a change.
    @Published var zoom = ZoomCommand(kind: .fit, serial: 0)
    var thumbnails: [URL: NSImage] = [:]
    /// Bumped when a file changes (rotated), so its thumbnail is made again.
    @Published private(set) var revisions: [URL: Int] = [:]
    private var cache: [URL: NSImage] = [:]
    private var loadTask: Task<Void, Never>?

    struct ZoomCommand: Equatable { enum Kind { case fit, actual, zoomIn, zoomOut }; var kind: Kind; var serial: Int }

    init(urls: [URL], index: Int) {
        self.urls = urls
        self.index = index
        load()
    }

    var current: URL? { urls.indices.contains(index) ? urls[index] : nil }
    var canRotate: Bool { current.map(ImageFile.canRotate) ?? false }

    func step(_ delta: Int) { go(to: index + delta) }

    func go(to newIndex: Int) {
        guard !urls.isEmpty else { return }
        let clamped = min(max(newIndex, 0), urls.count - 1)
        guard clamped != index else { return }
        index = clamped
        load()
    }

    func command(_ kind: ZoomCommand.Kind) { zoom = ZoomCommand(kind: kind, serial: zoom.serial + 1) }

    /// Decodes the picture off the main thread; the neighbours are decoded too, so stepping is instant.
    func load(fresh: Bool = false) {
        guard let url = current else { image = nil; return }
        message = nil
        failed = false
        if fresh { cache[url] = nil; thumbnails[url] = nil; revisions[url, default: 0] += 1 }
        if let cached = cache[url] {
            image = cached
        } else {
            image = nil
        }
        command(.fit)
        loadTask?.cancel()
        let wanted = [index, index + 1, index - 1].filter(urls.indices.contains).map { urls[$0] }
        loadTask = Task {
            for target in wanted where cache[target] == nil {
                let decoded = await Task.detached(priority: .userInitiated) { ImageFile.decode(target) }.value
                if Task.isCancelled { return }
                if let decoded { cache[target] = decoded }
                if target == current {
                    image = decoded
                    failed = decoded == nil
                    command(.fit)
                }
            }
            // Keep a few pictures only; full-size photos are large.
            let keep = Set(wanted)
            cache = cache.filter { keep.contains($0.key) }
        }
        Task {
            let small = await Task.detached(priority: .utility) { ImageFile.thumbnail(url, size: 96) }.value
            if url == current { backdrop = small }
        }
        details = nil
        Task {
            let found = await Task.detached(priority: .utility) { await FileDetails.load(url, isPackage: false) }.value
            if url == current { details = found }
        }
    }

    // MARK: Changes

    func rotate(clockwise: Bool) {
        guard let url = current else { return }
        do {
            try ImageFile.rotate(url, clockwise: clockwise)
            load(fresh: true)
            let manager = FileUndo.current
            let action = String(localized: "Rotate")
            // Undo turns it back the other way (and redo turns it again).
            manager?.registerUndo(withTarget: self) { model in
                MainActor.assumeIsolated { model.undoRotation(url, clockwise: !clockwise, manager: manager, action: action) }
            }
            manager?.setActionName(action)
        } catch {
            message = error.localizedDescription
        }
    }

    private func undoRotation(_ url: URL, clockwise: Bool, manager: UndoManager?, action: String) {
        guard (try? ImageFile.rotate(url, clockwise: clockwise)) != nil else { return }
        if url == current { load(fresh: true) } else { cache[url] = nil; thumbnails[url] = nil; revisions[url, default: 0] += 1 }
        manager?.registerUndo(withTarget: self) { model in
            MainActor.assumeIsolated { model.undoRotation(url, clockwise: !clockwise, manager: manager, action: action) }
        }
        manager?.setActionName(action)
    }

    func trash() {
        guard let url = current else { return }
        FileQueue.trash([url])
        if !FileManager.default.fileExists(atPath: url.path) { removeCurrent() }
    }

    func move(to folder: URL) {
        guard let url = current else { return }
        let target = folder.appendingPathComponent(url.lastPathComponent)
        if folder.standardizedFileURL == url.deletingLastPathComponent().standardizedFileURL { return }
        do {
            if FileManager.default.fileExists(atPath: target.path) {
                throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: target.path])
            }
            try FileManager.default.moveItem(at: url, to: target)
            FileUndo.moved([FileUndo.Step(from: url, to: target)],
                           action: String(localized: "Move", comment: "Undo action name (Edit > Undo Move)"))
            removeCurrent()
            message = String(localized: "Moved to “\(folder.lastPathComponent)”.")
        } catch {
            message = error.localizedDescription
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
        // A change of case only ("IMG" to "img") is the same file on this disk, not a clash.
        let sameFile = target.path.lowercased() == url.path.lowercased()
        if !sameFile, FileManager.default.fileExists(atPath: target.path) {
            message = String(localized: "“\(file)” already exists in this folder.")
            return
        }
        do {
            try FileManager.default.moveItem(at: url, to: target)
            FileUndo.moved([FileUndo.Step(from: url, to: target)],
                           action: String(localized: "Rename", comment: "Undo action name (Edit > Undo Rename)"))
            replace(url, with: target)
        } catch {
            message = error.localizedDescription
        }
    }

    private func replace(_ old: URL, with new: URL) {
        guard let i = urls.firstIndex(of: old) else { return }
        urls[i] = new
        cache[new] = cache.removeValue(forKey: old)
        thumbnails[new] = thumbnails.removeValue(forKey: old)
        if i == index { message = nil }
    }

    private func removeCurrent() {
        guard let url = current else { return }
        cache[url] = nil
        thumbnails[url] = nil
        urls.remove(at: index)
        if urls.isEmpty { NSApp.keyWindow?.close(); return }
        index = min(index, urls.count - 1)
        load()
    }
}

// MARK: - Files

enum ImageFile {
    /// ImageIO can write a new orientation into these without decoding the pixels.
    private static let rotatable: Set<String> = ["public.jpeg", "public.heic", "public.heif", "public.png",
                                                 "public.tiff", "com.adobe.photoshop-image"]

    static func canRotate(_ url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(source) as String? else { return false }
        return rotatable.contains(type) && CGImageSourceGetCount(source) == 1
    }

    /// The picture upright (its orientation tag applied) at full size; GIFs keep their animation.
    nonisolated static func decode(_ url: URL) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        if CGImageSourceGetCount(source) > 1 { return NSImage(contentsOf: url) }
        let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let w = p?[kCGImagePropertyPixelWidth] as? Int ?? 0, h = p?[kCGImagePropertyPixelHeight] as? Int ?? 0
        guard w > 0, h > 0 else { return NSImage(contentsOf: url) }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(w, h),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    nonisolated static func thumbnail(_ url: URL, size: Int) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: size,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    /// EXIF orientation after a quarter turn. 1, 6, 3, 8 are the plain ones going clockwise;
    /// 2, 7, 4, 5 the mirrored ones in the same order.
    static func turned(_ orientation: Int, clockwise: Bool) -> Int {
        let plain = [1, 6, 3, 8], mirrored = [2, 7, 4, 5]
        let ring = mirrored.contains(orientation) ? mirrored : plain
        let i = ring.firstIndex(of: orientation) ?? 0
        return ring[(i + (clockwise ? 1 : 3)) % 4]
    }

    enum Failure: LocalizedError {
        case unsupported
        var errorDescription: String? { String(localized: "This kind of picture cannot be rotated without re-saving it.") }
    }

    /// Writes the turned orientation into the file. The new file is written aside and swapped in,
    /// so a failure leaves the picture as it was.
    static func rotate(_ url: URL, clockwise: Bool) throws {
        guard canRotate(url), let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let type = CGImageSourceGetType(source) else { throw Failure.unsupported }
        let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let now = (p?[kCGImagePropertyOrientation] as? Int) ?? 1
        let next = turned(now, clockwise: clockwise)
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type, 1, nil) else { throw Failure.unsupported }
        let options: [CFString: Any] = [kCGImageDestinationOrientation: next]
        var error: Unmanaged<CFError>?
        guard CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, &error) else {
            throw error?.takeRetainedValue() ?? Failure.unsupported
        }
        let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        let temporary = folder.appendingPathComponent(url.lastPathComponent)
        try data.write(to: temporary, options: .atomic)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
        try? FileManager.default.removeItem(at: folder)
    }
}

// MARK: - Window and keys

final class ViewerWindow: NSWindow, NSWindowDelegate {
    var model: ViewerModel?

    /// Edit > Undo in the viewer undoes in the browser, where trash, move and rotate were registered.
    // Full screen: the empty toolbar would cover the header with a dark band, so it goes away
    // while the window fills the screen.
    func windowWillEnterFullScreen(_ notification: Notification) {
        MainActor.assumeIsolated { toolbar?.isVisible = false; model?.fullScreen = true }
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        MainActor.assumeIsolated { toolbar?.isVisible = true; model?.fullScreen = false }
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        MainActor.assumeIsolated { FileUndo.current }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if MainActor.assumeIsolated({ handle(event) }) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, !event.modifierFlags.contains(.command),
           MainActor.assumeIsolated({ handle(event) }) { return }
        super.sendEvent(event)
    }

    @MainActor private func handle(_ event: NSEvent) -> Bool {
        // While a name is typed the keys belong to the text field.
        guard let model, attachedSheet == nil, !(firstResponder is NSText) else { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let key = event.charactersIgnoringModifiers ?? ""
        if flags == .command || flags == [.command, .shift] {
            switch key {
            case "+", "=": model.command(.zoomIn)
            case "-": model.command(.zoomOut)
            case "0": model.command(.fit)
            case "1": model.command(.actual)
            case "r", "R": if model.canRotate { model.rotate(clockwise: true) }
            case "l", "L": if model.canRotate { model.rotate(clockwise: false) }
            case "i": model.showInfo.toggle()
            case "w": close()
            default:
                if event.keyCode == 51 || event.keyCode == 117 { model.trash(); return true }   // ⌘⌫
                return false
            }
            return true
        }
        guard flags.isEmpty || flags == .shift else { return false }
        switch event.keyCode {
        case 123, 126, 116: model.step(-1)          // ←, ↑, Page Up
        case 124, 125, 121, 49: model.step(1)       // →, ↓, Page Down, Space
        case 115: model.go(to: 0)                   // Home
        case 119: model.go(to: model.urls.count - 1) // End
        case 53:                                    // Esc: leave full screen first, then close
            if styleMask.contains(.fullScreen) { toggleFullScreen(nil) } else { close() }
        default: return false
        }
        return true
    }
}

// MARK: - Views

private struct ViewerView: View {
    @ObservedObject var model: ViewerModel
    @ObservedObject private var settings = Settings.shared

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ZStack {
                    if !settings.viewerGlass { Color.black }
                    if let image = model.image {
                        ImageCanvas(image: image, zoom: model.zoom, glass: settings.viewerGlass) { model.step($0) }
                    } else if model.failed {
                        Text("This picture cannot be shown.").foregroundStyle(.secondary)
                    } else {
                        ProgressView().controlSize(.small)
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
                if model.showInfo {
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
                        ViewerActions(model: model)
                    }
                }
                .padding(.leading, model.fullScreen ? 12 : 86)
                .padding(.trailing, 12)
                .frame(height: 52)
            }
        }
        .ignoresSafeArea(.container, edges: .top)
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
                        .scaledToFill()
                        .blur(radius: 80, opaque: true)
                        .opacity(0.7)
                        .animation(.easeInOut(duration: 0.3), value: model.backdrop)
                }
                Color.black.opacity(0.35)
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
            // The name takes the room left between the arrows and the tools, cut in the middle
            // when it does not fit; the count stays whole.
            HStack(spacing: 8) {
                Text("\(model.index + 1) / \(model.urls.count)").monospacedDigit().foregroundStyle(.secondary)
                    .fixedSize()
                NameField(model: model)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity)
            .headerCapsule()
        }
    }
}

/// The picture's name; a click makes the name (not the extension) editable, Return renames,
/// Esc or clicking elsewhere leaves it as it was.
private struct NameField: View {
    @ObservedObject var model: ViewerModel
    @State private var editing = false
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        let url = model.current
        let ext = url?.pathExtension ?? ""
        if editing, let url {
            HStack(spacing: 0) {
                TextField("", text: $text)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit { model.rename(to: text); editing = false }
                    .onExitCommand { editing = false }
                    .onChange(of: focused) { _, now in if !now { editing = false } }
                    .onChange(of: model.index) { editing = false }
                    .accessibilityLabel("Name")
                if !ext.isEmpty { Text(".\(ext)").foregroundStyle(.secondary).fixedSize() }
            }
            .onAppear {
                text = url.deletingPathExtension().lastPathComponent
                focused = true
            }
        } else {
            Button { if url != nil { editing = true } } label: {
                Text(url?.lastPathComponent ?? "")
                    .lineLimit(1).truncationMode(.middle)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Click to rename")
            .accessibilityHint("Click to rename")
        }
    }
}

/// Zoom, rotate, move, trash and what is shown, at the right of the header.
private struct ViewerActions: View {
    @ObservedObject var model: ViewerModel
    @ObservedObject private var favorites = FavoritesStore.shared

    var body: some View {
        HStack(spacing: HeaderBar<EmptyView>.gap) {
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
            HStack(spacing: 0) {
                Button { model.rotate(clockwise: false) } label: { ViewerIcon("rotate.left", "Rotate Left") }
                    .help(model.canRotate ? String(localized: "Rotate Left") : String(localized: "This kind of picture cannot be rotated without re-saving it."))
                    .disabled(!model.canRotate)
                Button { model.rotate(clockwise: true) } label: { ViewerIcon("rotate.right", "Rotate Right") }
                    .help(model.canRotate ? String(localized: "Rotate Right") : String(localized: "This kind of picture cannot be rotated without re-saving it."))
                    .disabled(!model.canRotate)
            }
            .headerCapsule()
            HStack(spacing: 0) {
                HeaderIcon {
                    Menu {
                        ForEach(favorites.items) { favorite in
                            Button(favorite.name) { model.move(to: favorite.url) }
                        }
                        Divider()
                        Button("Choose Folder…") { model.chooseFolderAndMove() }
                    } label: { ViewerIcon("folder", "Move to Folder") }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                }
                .help("Move to Folder")
                Button { model.trash() } label: { ViewerIcon("trash", "Move to Trash") }.help("Move to Trash")
            }
            .headerCapsule()
            HStack(spacing: 0) {
                Button { model.showStrip.toggle() } label: { ViewerIcon("rectangle.bottomthird.inset.filled", "Show Thumbnails") }
                    .buttonStyle(HeaderIconButtonStyle(selected: model.showStrip)).help("Show Thumbnails")
                Button { model.showInfo.toggle() } label: { ViewerIcon("info.circle", "Show Info") }
                    .buttonStyle(HeaderIconButtonStyle(selected: model.showInfo)).help("Show Info")
            }
            .headerCapsule()
        }
        .buttonStyle(HeaderIconButtonStyle())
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

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 6) {
                    ForEach(Array(model.urls.enumerated()), id: \.element) { i, url in
                        Thumb(model: model, url: url, selected: i == model.index)
                            .id(url)
                            .onTapGesture { model.go(to: i) }
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
            }
            .frame(height: 80)
            .onChange(of: model.index, initial: true) {
                if let url = model.current { withAnimation { proxy.scrollTo(url, anchor: .center) } }
            }
        }
    }

    private struct Thumb: View {
        @ObservedObject var model: ViewerModel
        let url: URL
        let selected: Bool
        @State private var image: NSImage?

        var body: some View {
            ZStack {
                if let image {
                    Image(nsImage: image).resizable().scaledToFill()
                } else {
                    Color(white: 0.15)
                }
            }
            .frame(width: 64, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(selected ? Color.accentColor : .clear, lineWidth: 2))
            .task(id: "\(url.path)#\(model.revisions[url] ?? 0)") {
                if let cached = model.thumbnails[url] { image = cached; return }
                let made = await Task.detached(priority: .utility) { ImageFile.thumbnail(url, size: 128) }.value
                model.thumbnails[url] = made
                image = made
            }
        }
    }
}

private struct InfoPanel: View {
    @ObservedObject var model: ViewerModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let url = model.current {
                    Text(url.lastPathComponent).font(.headline).lineLimit(3).textSelection(.enabled)
                    let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                    if let size = v?.fileSize { row(String(localized: "Size"), Format.size.string(fromByteCount: Int64(size))) }
                    if let d = v?.contentModificationDate { row(String(localized: "Modified"), Format.date.string(from: d)) }
                    row(String(localized: "Where"), (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                }
                if let details = model.details {
                    Divider()
                    ForEach(details.rows, id: \.self) { r in
                        if let link = r.link {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(r.label).font(.caption).foregroundStyle(.secondary)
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

    private func row(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption).foregroundStyle(.secondary)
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
    let zoom: ViewerModel.ZoomCommand
    let glass: Bool
    let step: (Int) -> Void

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
        scroll.drawsBackground = !glass
        scroll.contentView.drawsBackground = !glass
        guard let view = scroll.documentView as? PictureView else { return }
        if view.image !== image {
            view.image = image
            // Actual size = one picture pixel per point, as Preview shows it.
            let pixels = image.representations.first.map { NSSize(width: $0.pixelsWide, height: $0.pixelsHigh) } ?? image.size
            let size = pixels.width > 0 ? pixels : image.size
            view.frame = NSRect(origin: .zero, size: size)
        }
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
    }

    @MainActor func toggleFit() { apply(fitting ? .actual : .fit) }

    private var centre: NSPoint { NSPoint(x: contentView.bounds.midX, y: contentView.bounds.midY) }

    override func magnify(with event: NSEvent) {
        fitting = false
        super.magnify(with: event)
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
