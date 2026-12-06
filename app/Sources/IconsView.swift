import AppKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// Icons with thumbnails, in a grid.
struct IconsView: View {
    @ObservedObject var tab: TabModel
    let window: WindowModel
    let pane: PaneModel
    @State private var anchor: URL?
    /// Width of the grid, to know how many icons a row holds for ↑ and ↓.
    @State private var gridWidth: CGFloat = 0
    @FocusState private var focused: Bool
    @ObservedObject private var settings = Settings.shared
    @ObservedObject private var tint = IconTint.shared
    @StateObject private var dragger = IconDragger()
    /// The item whose name is being edited in place.
    @State private var renaming: URL?
    /// An item to select once the listing shows it (a new folder, a renamed item).
    @State private var selectWhenListed: URL?
    /// The selection rectangle while dragging from empty space, and the selection it started from.
    @State private var band: CGRect?
    @State private var bandBase: Set<URL>?
    @State private var bandRefused = false
    /// Height of the visible area, so empty space below the icons can start a selection drag too.
    @State private var viewHeight: CGFloat = 0
    nonisolated private static let gridSpace = "iconGrid"

    private var cellWidth: CGFloat { max(104, settings.gridIconSize + 40) }
    private var columns: [GridItem] { [GridItem(.adaptive(minimum: cellWidth, maximum: cellWidth * 1.35), spacing: 8)] }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(tab.items) { item in
                        IconCell(item: item, selected: tab.selection.contains(item.url), size: settings.gridIconSize,
                                 renaming: renaming.map { Self.same($0, item.url) } ?? false, onRename: { finishRename(item, $0) },
                                 onHover: { inside in
                                     if inside { dragger.hovered = item } else if dragger.hovered?.url == item.url { dragger.hovered = nil }
                                 })
                            .id(item.url)
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.gridSpace)) } action: { dragger.frames[item.url] = $0 }
                            .onTapGesture(count: 2) { tab.open(item) }
                            .simultaneousGesture(TapGesture().onEnded { select(item) })
                            .contextMenu {
                                ActionMenuContent(actions: FileActions.menu(
                                    for: tab.selection.contains(item.url) ? tab.selectedItems : [item],
                                    tab: tab, window: window))
                            }
                            // Drags start in IconDragger (AppKit), so they carry the whole selection.
                            .onDrop(of: Self.dropTypes, isTargeted: nil) { providers in
                                guard item.isBrowsable else { return false }
                                return dropped(providers, into: item.url)
                            }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, minHeight: viewHeight, alignment: .topLeading)
                .contentShape(Rectangle())
                .coordinateSpace(.named(Self.gridSpace))
                .overlay(alignment: .topLeading) {
                    if let band {
                        Rectangle()
                            .fill(Color(nsColor: tint.color).opacity(0.15))
                            .strokeBorder(Color(nsColor: tint.color).opacity(0.6), lineWidth: 1)
                            .frame(width: band.width, height: band.height)
                            .offset(x: band.minX, y: band.minY)
                            .allowsHitTesting(false)
                    }
                }
                .gesture(selectionDrag)
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { gridWidth = $0.width; viewHeight = $0.height }
            .contentShape(Rectangle())
            .onTapGesture { tab.selection = []; focused = true }
            .contextMenu { ActionMenuContent(actions: FileActions.menu(for: [], tab: tab, window: window)) }
            .onDrop(of: Self.dropTypes, isTargeted: nil) { providers in
                guard !tab.isVirtual else { return false }
                return dropped(providers, into: tab.url)
            }
            .onAppear { dragger.tab = tab; dragger.start() }
            .onDisappear { dragger.stop() }
            .onChange(of: tab.url) { _, _ in dragger.tab = tab; dragger.frames = [:] }
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onChange(of: focused) { _, now in if now { window.focus(pane) } }
            .onKeyPress(.return) {
                guard renaming == nil else { return .ignored }
                tab.openSelection(); return .handled
            }
            .onKeyPress(.space) {
                guard renaming == nil else { return .ignored }
                if tab.url.isRemote { RemoteFiles.quickLook(tab.selectedItems) } else { QuickLook.shared.toggle(tab.selectedURLs) }
                return .handled
            }
            .onKeyPress(.delete) {
                guard renaming == nil else { return .ignored }
                tab.goUp(); return .handled
            }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                guard renaming == nil else { return .ignored }
                moveSelection(press.key, extend: press.modifiers.contains(.shift), proxy: proxy)
                return .handled
            }
            .onCommand(#selector(NSResponder.selectAll(_:))) { tab.selection = Set(tab.items.map(\.url)) }
            .onCopyCommand { tab.selectedURLs.map { NSItemProvider(object: $0 as NSURL) } }
            .onCutCommand {
                Clipboard.cut(tab.selectedURLs)
                return tab.selectedURLs.map { NSItemProvider(object: $0 as NSURL) }
            }
            .onPasteCommand(of: [.fileURL]) { _ in Clipboard.paste(into: tab.url) }
            // A new folder shows up in the listing a moment after it is made.
            .onChange(of: tab.items.map(\.url)) { _, _ in selectListed() }
            .onChange(of: tab.renameRequest) { _, url in
                // The name turns into a text field under the icon, as in Finder.
                guard let url else { return }
                tab.renameRequest = nil
                renaming = url
                select(whenListed: url)
                proxy.scrollTo(url)
            }
        }
    }

    /// Dragging from empty space draws a rectangle and selects the icons it touches, as in
    /// Finder. ⌘ toggles them against the earlier selection, ⇧ adds them to it. A drag that
    /// starts on an icon moves files instead (IconDragger).
    private var selectionDrag: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.gridSpace))
            .onChanged { drag in
                if bandRefused { return }
                if bandBase == nil {
                    let present = Set(tab.items.map(\.url))
                    if dragger.frames.contains(where: { present.contains($0.key) && $0.value.contains(drag.startLocation) }) {
                        bandRefused = true
                        return
                    }
                    let flags = NSEvent.modifierFlags
                    bandBase = flags.contains(.command) || flags.contains(.shift) ? tab.selection : []
                    focused = true
                }
                guard let base = bandBase else { return }
                let rect = CGRect(x: min(drag.startLocation.x, drag.location.x), y: min(drag.startLocation.y, drag.location.y),
                                  width: abs(drag.location.x - drag.startLocation.x), height: abs(drag.location.y - drag.startLocation.y))
                band = rect
                let present = Set(tab.items.map(\.url))
                let hit = Set(dragger.frames.filter { present.contains($0.key) && $0.value.intersects(rect) }.map(\.key))
                let next = NSEvent.modifierFlags.contains(.command) ? base.symmetricDifference(hit) : base.union(hit)
                if next != tab.selection { tab.selection = next }
            }
            .onEnded { _ in
                if bandBase != nil { QuickLook.shared.update(tab.selectedURLs) }
                band = nil
                bandBase = nil
                bandRefused = false
            }
    }

    private func select(_ item: FileItem) {
        focused = true
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            if tab.selection.contains(item.url) { tab.selection.remove(item.url) } else { tab.selection.insert(item.url) }
            anchor = item.url
        } else if flags.contains(.shift), let anchor,
                  let a = tab.items.firstIndex(where: { $0.url == anchor }),
                  let b = tab.items.firstIndex(where: { $0.url == item.url }) {
            tab.selection = Set(tab.items[min(a, b)...max(a, b)].map(\.url))
        } else {
            tab.selection = [item.url]
            anchor = item.url
        }
        QuickLook.shared.update(tab.selectedURLs)
    }

    /// Icons in one row of the adaptive grid: as many minimum-width cells as fit, with the
    /// grid's padding (12 on each side) and spacing (8).
    private var perRow: Int { max(1, Int((gridWidth - 24 + 8) / (cellWidth + 8))) }

    /// Arrow keys: left/right by one, up/down by a row. With Shift the selection grows from
    /// the anchor instead of moving.
    private func moveSelection(_ key: KeyEquivalent, extend: Bool, proxy: ScrollViewProxy) {
        guard !tab.items.isEmpty else { return }
        let leadIndex = anchorLead
        let current = leadIndex ?? tab.items.firstIndex { tab.selection.contains($0.url) } ?? -1
        var next = current
        switch key {
        case .leftArrow: next -= 1
        case .rightArrow: next += 1
        case .upArrow: next -= perRow
        default: next += perRow
        }
        next = max(0, min(tab.items.count - 1, next))
        let url = tab.items[next].url
        if extend, let anchor, let a = tab.items.firstIndex(where: { $0.url == anchor }) {
            tab.selection = Set(tab.items[min(a, next)...max(a, next)].map(\.url))
            lead = url
        } else {
            tab.selection = [url]
            anchor = url
            lead = nil
        }
        proxy.scrollTo(url)
        QuickLook.shared.update(tab.selectedURLs)
    }

    /// The moving end of a Shift-arrow selection (the anchor stays put).
    @State private var lead: URL?
    private var anchorLead: Int? {
        guard let lead, tab.selection.contains(lead) else { return nil }
        return tab.items.firstIndex { $0.url == lead }
    }

    private func select(whenListed url: URL) {
        selectWhenListed = url
        selectListed()
    }

    private func selectListed() {
        guard let url = selectWhenListed, let item = tab.items.first(where: { Self.same($0.url, url) }) else { return }
        tab.selection = [item.url]
        selectWhenListed = nil
    }

    /// A new folder's address has no trailing slash, the listing's has one.
    private static func same(_ a: URL, _ b: URL) -> Bool {
        a.scheme == b.scheme && a.host == b.host && a.port == b.port && a.path == b.path
    }

    /// nil: the edit was cancelled (Escape).
    private func finishRename(_ item: FileItem, _ name: String?) {
        renaming = nil
        focused = true
        guard let name, !name.isEmpty, name != item.name else { return }
        if let renamed = FileQueue.rename(item.url, to: name) { select(whenListed: renamed) }
    }

    /// Files, folders, and server items dragged from Bamboo (their address type).
    static let dropTypes: [UTType] = [.fileURL, UTType(importedAs: RemoteDragItem.addressType.rawValue)]

    private func dropped(_ providers: [NSItemProvider], into folder: URL) -> Bool {
        Task { @MainActor in
            var urls: [URL] = []
            for provider in providers {
                if let url = await Self.url(from: provider) { urls.append(url) }
            }
            drop(urls, into: folder)
        }
        return true
    }

    private static func url(from provider: NSItemProvider) async -> URL? {
        let address = RemoteDragItem.addressType.rawValue
        if provider.hasItemConformingToTypeIdentifier(address) {
            return await withCheckedContinuation { done in
                _ = provider.loadDataRepresentation(forTypeIdentifier: address) { data, _ in
                    done.resume(returning: data.flatMap { URL(string: String(decoding: $0, as: UTF8.self)) })
                }
            }
        }
        return await withCheckedContinuation { done in
            _ = provider.loadObject(ofClass: NSURL.self) { object, _ in
                done.resume(returning: (object as? NSURL) as URL?)
            }
        }
    }

    private func drop(_ urls: [URL], into folder: URL) {
        let sources = urls.filter { $0.deletingLastPathComponent().standardizedFileURL != folder.standardizedFileURL && $0 != folder }
        guard !sources.isEmpty else { return }
        let op = DropRules.operation(sources: sources, folder: folder, mask: [.copy, .move])
        if op == .move { FileQueue.shared.move(sources, to: folder) } else { FileQueue.shared.copy(sources, to: folder) }
    }
}

private struct IconCell: View {
    let item: FileItem
    let selected: Bool
    let size: CGFloat
    let renaming: Bool
    let onRename: (String?) -> Void
    let onHover: (Bool) -> Void
    @State private var thumbnail: NSImage?
    @State private var hovering = false
    @Environment(\.colorSchemeContrast) private var contrast

    /// Hover uses the same shapes as the selection (a box round the icon, a pill round the
    /// name), only fainter, so the two read as one family.
    private var iconWash: Double {
        selected ? (contrast == .increased ? 0.45 : 0.25) : hovering ? (contrast == .increased ? 0.22 : 0.12) : 0
    }

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: thumbnail ?? item.icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .padding(4)
                .background(Color.secondary.opacity(iconWash), in: RoundedRectangle(cornerRadius: 8))
            HStack(spacing: 3) {
                ForEach(TagStore.shared.colors(of: item), id: \.self) { color in
                    Circle().fill(Color(nsColor: color)).frame(width: 8, height: 8)
                }
            }
            .frame(height: item.tags.isEmpty ? 0 : 8)
            if renaming {
                RenameField(name: item.name, isFolder: item.isDirectory, done: onRename)
                    .frame(width: max(104, size + 40) - 8)
            } else {
                Text(item.name)
                    .font(.callout)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .truncationMode(.middle)
                    .padding(.horizontal, 4)
                    .foregroundStyle(item.isHidden ? .secondary : .primary)
                    .background(Color.bambooTint.opacity(selected ? 0.42 : hovering ? 0.16 : 0), in: RoundedRectangle(cornerRadius: 4))
            }
        }
        .frame(width: max(104, size + 40), height: size + 56, alignment: .top)
        .contentShape(Rectangle())
        .onHover { hovering = $0; onHover($0) }
        // One element for VoiceOver: the name, its tags, and whether it is selected.
        .accessibilityElement(children: renaming ? .contain : .ignore)
        .accessibilityLabel(item.tags.isEmpty ? item.name
            : String(localized: "\(item.name), tags: \(item.tags.joined(separator: ", "))", comment: "VoiceOver: a file name, then its tag names"))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .task(id: "\(item.url.absoluteString)#\(Thumbnails.bucket(size))#\(item.modified?.timeIntervalSinceReferenceDate ?? 0)") { thumbnail = await Thumbnails.image(for: item.url, size: size) }
    }
}

/// The name under an icon while it is being renamed. Return renames, Escape cancels, and
/// clicking elsewhere keeps the new name, as in Finder.
private struct RenameField: View {
    let name: String
    let isFolder: Bool
    let done: (String?) -> Void
    @State private var text = ""
    @State private var selection: TextSelection?
    @State private var finished = false
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text, selection: $selection)
            .textFieldStyle(.roundedBorder)
            .font(.callout)
            .multilineTextAlignment(.center)
            .focused($focused)
            .onAppear {
                text = name
                // A file's name is selected without its extension, a folder's whole.
                let base = isFolder ? name : (name as NSString).deletingPathExtension
                let end = text.index(text.startIndex, offsetBy: base.isEmpty ? text.count : base.count)
                selection = TextSelection(range: text.startIndex..<end)
                focused = true
            }
            .onSubmit { finish(text) }
            .onExitCommand { finish(nil) }
            .onChange(of: focused) { _, now in if !now { finish(text) } }
    }

    private func finish(_ value: String?) {
        guard !finished else { return }
        finished = true
        done(value)
    }
}

/// Starts drags in the icons grid with AppKit. SwiftUI's onDrag carries one item; this carries
/// every selected item, and server files go out as file promises (RemoteDragItem), as in the
/// details view.
@MainActor
final class IconDragger: NSObject, ObservableObject, NSDraggingSource {
    /// The cell under the pointer, set by the cells.
    var hovered: FileItem?
    weak var tab: TabModel?
    /// Where each icon is in the grid, for the selection rectangle. Not published: it changes
    /// on every layout and nothing redraws from it.
    var frames: [URL: CGRect] = [:]
    private var monitor: Any?
    private var pressed: (item: FileItem, point: NSPoint, window: NSWindow)?

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        pressed = nil
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            if let item = hovered, let window = event.window { pressed = (item, event.locationInWindow, window) } else { pressed = nil }
        case .leftMouseDragged:
            guard let pressed, event.window === pressed.window else { return }
            let point = event.locationInWindow
            guard hypot(point.x - pressed.point.x, point.y - pressed.point.y) > 4 else { return }
            self.pressed = nil
            begin(with: pressed.item, event: event, in: pressed.window)
        default:
            pressed = nil
        }
    }

    private func begin(with item: FileItem, event: NSEvent, in window: NSWindow) {
        guard let tab, let view = window.contentView else { return }
        // Dragging an item outside the selection drags that item alone, as in Finder.
        if !tab.selection.contains(item.url) { tab.selection = [item.url] }
        let items = tab.selectedItems.isEmpty ? [item] : tab.selectedItems
        let point = view.convert(event.locationInWindow, from: nil)
        let side: CGFloat = 48
        let dragging = items.enumerated().map { index, file in
            let writer: NSPasteboardWriting = file.url.isFileURL ? file.url as NSURL : RemoteDragItem(file)
            let drag = NSDraggingItem(pasteboardWriter: writer)
            // A small stack under the pointer.
            let step = CGFloat(min(index, 4)) * 6
            drag.setDraggingFrame(NSRect(x: point.x - side / 2 + step, y: point.y - side / 2 - step, width: side, height: side),
                                  contents: file.icon)
            return drag
        }
        view.beginDraggingSession(with: dragging, event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // The same as the details view.
        context == .outsideApplication ? [.copy, .move, .link] : [.copy, .move]
    }
}

/// Quick Look thumbnails, cached in memory.
@MainActor
enum Thumbnails {
    private static let cache = NSCache<NSString, NSImage>()

    /// Thumbnails are made in a few sizes, so zooming does not ask Quick Look at every step.
    static func bucket(_ size: CGFloat) -> CGFloat { [32, 64, 128, 256].first { $0 >= size } ?? 256 }

    static func image(for url: URL, size: CGFloat = 64) async -> NSImage? {
        // No thumbnails over the network yet: server files show their type's icon.
        guard url.isFileURL else { return nil }
        let side = bucket(size)
        // The date is part of the key, so a file changed on disk gets a new thumbnail.
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let key = "\(url.absoluteString)#\(side)#\(modified?.timeIntervalSinceReferenceDate ?? 0)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: side, height: side),
                                                   scale: scale, representationTypes: .thumbnail)
        guard let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) else { return nil }
        let image = rep.nsImage
        cache.setObject(image, forKey: key)
        return image
    }
}

