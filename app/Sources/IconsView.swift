import AppKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// Icons with thumbnails, in a grid; and the List view, which is the same grid turned on its side: names
/// only, down and then on in the next column, scrolled sideways.
struct IconsView: View {
    @ObservedObject var tab: TabModel
    let window: WindowModel
    let pane: PaneModel
    /// The List view.
    var isList = false
    @State private var anchor: URL?
    /// What has been typed for type-select, and when the last key came.
    @State private var typed = ""
    @State private var typedAt = Date.distantPast
    /// Width of the grid, to know how many icons a row holds for ↑ and ↓.
    @State private var gridWidth: CGFloat = 0
    @FocusState private var focused: Bool
    @ObservedObject private var settings = Settings.shared
    @ObservedObject private var tint = IconTint.shared
    @StateObject private var dragger = IconDragger()
    @State private var spring = SpringLoader()
    /// The item whose name is being edited in place.
    @State private var renaming: URL?
    /// An item to select once the listing shows it (a new folder, a renamed item).
    @State private var selectWhenListed: URL?
    /// The selection rectangle while dragging from empty space, and the selection it started from.
    @State private var band: CGRect?
    @State private var bandBase: Set<URL>?
    @State private var bandRefused = false
    /// The items listed when the band started, and the band's moving corner in grid space.
    @State private var bandItems: Set<URL> = []
    @State private var bandStart: CGPoint = .zero
    @State private var bandEnd: CGPoint = .zero
    /// Scrolls while the band's corner is held at the top or bottom edge, as in Finder.
    @State private var autoscroll: Task<Void, Never>?
    @State private var scroll = ScrollPosition()
    @State private var isPlaced = false
    @State private var visible = CGRect.zero
    /// How long the content is in the direction it scrolls.
    @State private var contentHeight: CGFloat = 0
    /// Height of the visible area, so empty space below the icons can start a selection drag too.
    @State private var viewHeight: CGFloat = 0
    nonisolated private static let gridSpace = "iconGrid"

    private var mode: ViewMode { isList ? .list : .icons }
    private var iconSize: CGFloat { isList ? settings.listIconSize : settings.gridIconSize }
    private var lineHeight: CGFloat { max(22, settings.listIconSize + 6) }
    /// Width of the names in the List view: the longest one, within reason.
    @State private var nameWidth: CGFloat = 160
    /// Items in one line of the grid: a row of icons, or a column of the list.
    private var perLine: Int { isList ? max(1, Int((viewHeight - 24) / lineHeight)) : perRow }

    /// The headings with the items under them; one part without a heading when there are no groups.
    private struct Part: Identifiable {
        let id: Int
        let group: ItemGroup?
        let items: ArraySlice<FileItem>
    }
    private var parts: [Part] {
        let items = tab.items, groups = tab.groups
        guard !isList, !groups.isEmpty, groups.reduce(0, { $0 + $1.count }) == items.count else { return [Part(id: 0, group: nil, items: items[...])] }
        var from = 0
        return groups.enumerated().map { index, group in
            defer { from += group.count }
            return Part(id: index, group: group, items: items[from..<from + group.count])
        }
    }

    private var cellWidth: CGFloat { max(104, settings.gridIconSize + 40) }
    private var columns: [GridItem] { [GridItem(.adaptive(minimum: cellWidth, maximum: cellWidth * 1.35), spacing: 8)] }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(isList ? .horizontal : .vertical) {
                grid(proxy)
                .padding(12)
                .frame(minWidth: isList ? gridWidth : nil, maxWidth: .infinity, minHeight: viewHeight, alignment: .topLeading)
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
            // A sideways scroll view is only as high as what is in it: List shrank to its rows, which are
            // counted from that height, and never grew again.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .scrollPosition($scroll)
            .onScrollGeometryChange(for: CGRect.self) { $0.visibleRect } action: { _, rect in
                visible = rect
                // The first call comes before the view knows where its tab stood.
                guard isPlaced, !tab.items.isEmpty, tab.restoreTop == nil else { return }
                tab.scrollTop = isList ? rect.minX : rect.minY
                tab.scrollMode = mode
            }
            .onScrollGeometryChange(for: CGFloat.self) { isList ? $0.contentSize.width : $0.contentSize.height } action: { _, h in contentHeight = h }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { gridWidth = $0.width; viewHeight = $0.height }
            .contentShape(Rectangle())
            .onTapGesture { tab.selection = []; focused = true }
            .contextMenu { LazyMenu { ActionMenuContent(actions: FileActions.menu(for: [], tab: tab, window: window)) } }
            .onDrop(of: Self.dropTypes, isTargeted: nil) { providers in
                guard !tab.isVirtual else { return false }
                return dropped(providers, into: tab.url)
            }
            .onAppear {
                dragger.tab = tab; dragger.start()
                tab.restorePlace(in: mode)
                isPlaced = true
                let dragger = dragger
                tab.visibleItems = { [weak dragger] in dragger.map { Array($0.frames.keys) } ?? [] }
                scrollBack()
                // The keys went with the view this one replaces (DetailsView.takeKeysWhenShown).
                DispatchQueue.main.async {
                    guard window.activePane === pane, pane.activeTab === tab, !tab.isEditingPath, tab.searchText == nil,
                          let host = ToolbarRelayout.window(for: window), ToolbarRelayout.keysAreFree(in: host) else { return }
                    focused = true
                }
            }
            .onDisappear { dragger.stop() }
            .onChange(of: tab.url) { _, _ in
                dragger.tab = tab
                dragger.frames = [:]
                // The item under the pointer was one of the folder that was left (#228).
                dragger.forget()
                // A name field that went with its folder never says that it is done, and every key
                // was ignored from then on (#227).
                renaming = nil
            }
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onChange(of: focused) { _, now in if now { window.focus(pane) } }
            // Switch Pane (Tab, ⌃`) or a click on this pane's tabs or address: the grid of the
            // pane that became active takes the keys, as the list does (DetailsView.takeKeys).
            .onReceive(window.$activePaneIndex.removeDuplicates().dropFirst()) { index in
                guard renaming == nil, window.dualPane, window.panes.indices.contains(index),
                      window.panes[index] === pane, !(NSApp.keyWindow?.firstResponder is NSText), !tab.isEditingPath else { return }
                focused = true
            }
            .onKeyPress(.return) {
                guard renaming == nil else { return .ignored }
                tab.openSelection(); return .handled
            }
            .onKeyPress(.space) {
                guard renaming == nil else { return .ignored }
                // A space inside a name being typed ("my f" for "my file"), as in Finder and the list.
                if !typed.isEmpty, Date().timeIntervalSince(typedAt) <= 1 {
                    typeSelect(" ", proxy: proxy)
                    return .handled
                }
                if tab.url.isRemote { RemoteFiles.quickLook(tab.selectedItems) } else { QuickLook.shared.toggle(tab.selectedURLs) }
                return .handled
            }
            .onKeyPress(.delete) {
                guard renaming == nil else { return .ignored }
                tab.goUp(); return .handled
            }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                guard renaming == nil else { return .ignored }
                // ⌘↓ opens and ⌘↑ goes up, as in the list and in Finder.
                if press.modifiers.contains(.command) {
                    if press.key == .downArrow { tab.openSelection() } else if press.key == .upArrow { tab.goUp() } else { return .ignored }
                    return .handled
                }
                moveSelection(press.key, extend: press.modifiers.contains(.shift), proxy: proxy)
                return .handled
            }
            // Plain Tab switches panes; Shift-Tab goes on through the window's controls.
            .onKeyPress(keys: [.tab], phases: .down) { press in
                guard renaming == nil, window.dualPane, !press.modifiers.contains(.shift) else { return .ignored }
                window.switchPane()
                return .handled
            }
            // ⇧F2 opens the batch rename sheet, for one item too, as in the list (DetailsView's
            // keyDown). Plain F2 is the File menu's Rename.
            .onKeyPress(KeyEquivalent(Character(UnicodeScalar(NSF2FunctionKey)!)), phases: .down) { press in
                guard renaming == nil, press.modifiers.contains(.shift) else { return .ignored }
                if tab.url.isFileURL, !tab.isVirtual, !tab.selectedItems.isEmpty {
                    window.batchRename = BatchRenameRequest(tab: tab, items: tab.selectedItems)
                }
                return .handled
            }
            // Typing a name selects the first item that starts with it, as in Finder and the list.
            .onKeyPress(phases: .down) { press in
                guard renaming == nil, press.modifiers.isDisjoint(with: [.command, .control, .option]),
                      let typed = press.characters.first, !typed.isWhitespace, !typed.isNewline,
                      // Arrows and F-keys arrive as private-use characters (U+F700...).
                      typed.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && !(0xF700...0xF8FF).contains($0.value) })
                else { return .ignored }
                typeSelect(press.characters, proxy: proxy)
                return .handled
            }
            // ⌘A, ⌘C, ⌘X and ⌘V: the app delegate (EditResponder.swift).
            // A new folder shows up in the listing a moment after it is made.
            // (The listing as it is published, not an array of every address compared on each redraw.)
            .onReceive(tab.$items) { measureNames($0); selectListed(in: $0); if !$0.isEmpty { scrollBack() } }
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

    @ViewBuilder private func grid(_ proxy: ScrollViewProxy) -> some View {
        if isList {
            LazyHGrid(rows: Array(repeating: GridItem(.fixed(lineHeight), spacing: 0), count: perLine), alignment: .top, spacing: 12) {
                ForEach(tab.items) { cell($0) }
            }
        } else {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(parts) { part in
                    if let group = part.group {
                        Section {
                            ForEach(part.items) { cell($0) }
                        } header: {
                            GroupHeading(group: group)
                        }
                    } else {
                        ForEach(part.items) { cell($0) }
                    }
                }
            }
        }
    }

    private func cell(_ item: FileItem) -> some View {
        IconCell(item: item, selected: tab.selection.contains(item.url), size: iconSize, listWidth: isList ? nameWidth : nil,
                 renaming: renaming.map { Self.same($0, item.url) } ?? false, onRename: { finishRename(item, $0) },
                 onHover: { inside in
                     if inside { dragger.hovered = item } else if dragger.hovered?.url == item.url { dragger.hovered = nil }
                 })
            .id(item.url)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.gridSpace)) } action: { dragger.frames[item.url] = $0 }
            // A cell that left the grid (scrolled away, then sorted or resized
            // to somewhere else) must not keep its old place: the selection
            // rectangle also selected the icons that used to be under it.
            .onDisappear { dragger.frames[item.url] = nil }
            .onTapGesture(count: 2) { tab.open(item) }
            .simultaneousGesture(TapGesture().onEnded { select(item) })
            .contextMenu {
                // BAM-147: SwiftUI evaluates this block when it draws the cell, not
                // when the menu opens; the items are built in the body of a small
                // view, which only a menu that opens evaluates.
                LazyMenu {
                    ActionMenuContent(actions: FileActions.menu(
                        for: tab.selection.contains(item.url) ? tab.selectedItems : [item],
                        tab: tab, window: window))
                }
            }
            // Drags start in IconDragger (AppKit), so they carry the whole selection.
            .onDrop(of: Self.dropTypes, isTargeted: Binding(get: { false }, set: { over in
                // Held over a folder, the drag opens it.
                if over && item.isBrowsable {
                    spring.hover(item.url, stillOver: { true }, open: { tab.go(to: $0) })
                } else {
                    spring.leave(item.url)
                }
            })) { providers in
                spring.cancel()
                guard item.isBrowsable else { return false }
                return dropped(providers, into: item.url)
            }
    }

    /// The width of a column of the List view: as wide as the longest name, so that columns are not cut,
    /// but no name takes the whole window. Only the longest ones are measured.
    private func measureNames(_ items: [FileItem]) {
        guard isList else { return }
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        var longest: [(name: String, length: Int)] = []
        for item in items {
            let length = item.displayName.utf16.count
            if longest.count < 24 { longest.append((item.displayName, length)); longest.sort { $0.length > $1.length }; continue }
            guard length > longest[23].length else { continue }
            longest[23] = (item.displayName, length)
            longest.sort { $0.length > $1.length }
        }
        let widest = longest.map { ceil(($0.name as NSString).size(withAttributes: [.font: font]).width) }.max() ?? 0
        nameWidth = min(max(widest, 110), 340)
    }

    /// To the place the tab or the step of the history had (#43), once the grid is laid out.
    private func scrollBack() {
        guard tab.restoreTop != nil else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            guard let top = tab.restoreTop, !tab.items.isEmpty else { return }
            if isList { scroll.scrollTo(x: top) } else { scroll.scrollTo(y: top) }
            try? await Task.sleep(for: .milliseconds(100))
            // The scrolling itself was not noted while there was a place to go to.
            tab.scrollTop = top
            tab.scrollMode = mode
            tab.restoreTop = nil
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
                    // Built once per band, not on every mouse move.
                    bandItems = Set(tab.items.map(\.url))
                    if dragger.frames.contains(where: { bandItems.contains($0.key) && $0.value.contains(drag.startLocation) }) {
                        bandRefused = true
                        return
                    }
                    let flags = dragger.pressFlags
                    bandBase = flags.contains(.command) || flags.contains(.shift) ? tab.selection : []
                    bandStart = drag.startLocation
                    focused = true
                }
                bandEnd = drag.location
                updateBand()
                if edgeSpeed != 0, autoscroll == nil { startAutoscroll() }
            }
            .onEnded { _ in
                if bandBase != nil { QuickLook.shared.update(tab.selectedURLs) }
                autoscroll?.cancel()
                autoscroll = nil
                band = nil
                bandBase = nil
                bandRefused = false
                bandItems = []
            }
    }

    private func updateBand() {
        guard let base = bandBase else { return }
        let rect = CGRect(x: min(bandStart.x, bandEnd.x), y: min(bandStart.y, bandEnd.y),
                          width: abs(bandEnd.x - bandStart.x), height: abs(bandEnd.y - bandStart.y))
        band = rect
        let hit = Set(dragger.frames.filter { bandItems.contains($0.key) && $0.value.intersects(rect) }.map(\.key))
        let next = NSEvent.modifierFlags.contains(.command) ? base.symmetricDifference(hit) : base.union(hit)
        if next != tab.selection { tab.selection = next }
    }

    /// Points per frame to scroll: faster the further past the edge, nothing inside the view.
    private var edgeSpeed: CGFloat {
        guard band != nil, visible.height > 0 else { return 0 }
        let margin: CGFloat = 24
        let (corner, from, to) = isList ? (bandEnd.x, visible.minX, visible.maxX) : (bandEnd.y, visible.minY, visible.maxY)
        if corner < from + margin, from > 0 { return -min(40, max(2, (from + margin - corner) / 3)) }
        if corner > to - margin, to < contentHeight { return min(40, max(2, (corner - (to - margin)) / 3)) }
        return 0
    }

    /// The mouse may stay still at the edge, so no drag events come: a timer scrolls and moves
    /// the band's corner with the content.
    private func startAutoscroll() {
        autoscroll = Task {
            // The corner follows the offset the scroll view reports, not the one asked for: a
            // request can be clamped, coalesced or not applied yet, and the corner would drift.
            var offset: CGFloat { isList ? visible.minX : visible.minY }
            var shown = offset
            while !Task.isCancelled {
                let moved = offset - shown
                if moved != 0 {
                    shown = offset
                    if isList { bandEnd.x += moved } else { bandEnd.y += moved }
                    updateBand()
                }
                let speed = edgeSpeed
                if speed == 0 { break }
                let next = min(max(0, offset + speed), max(0, contentHeight - (isList ? visible.width : visible.height)))
                if next == offset { break }
                if isList { scroll.scrollTo(x: next) } else { scroll.scrollTo(y: next) }
                try? await Task.sleep(for: .milliseconds(16))
            }
            autoscroll = nil
        }
    }

    private func select(_ item: FileItem) {
        focused = true
        let flags = dragger.pressFlags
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

    /// Keys typed within a second build one name prefix; a pause starts a new one.
    private func typeSelect(_ characters: String, proxy: ScrollViewProxy) {
        let now = Date()
        typed = now.timeIntervalSince(typedAt) > 1 ? characters : typed + characters
        typedAt = now
        let match = tab.items.first {
            $0.displayName.range(of: typed, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil
        }
        guard let match else { NSSound.beep(); return }
        tab.selection = [match.url]
        anchor = match.url
        proxy.scrollTo(match.url)
        QuickLook.shared.update(tab.selectedURLs)
    }

    /// Arrow keys: left/right by one, up/down by a row (in the List view the other way round). With Shift the selection grows from
    /// the anchor instead of moving.
    private func moveSelection(_ key: KeyEquivalent, extend: Bool, proxy: ScrollViewProxy) {
        guard !tab.items.isEmpty else { return }
        let leadIndex = anchorLead
        let current = leadIndex ?? tab.items.firstIndex { tab.selection.contains($0.url) } ?? -1
        // In the List view the lines run down, so the arrows change places.
        let direction: GridStep.Direction
        switch key {
        case .leftArrow: direction = isList ? .lineUp : .back
        case .rightArrow: direction = isList ? .lineDown : .on
        case .upArrow: direction = isList ? .back : .lineUp
        default: direction = isList ? .on : .lineDown
        }
        let next = GridStep.next(from: current, direction, perLine: perLine, count: tab.items.count, groups: parts.compactMap(\.group))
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

    /// `items`: the listing about to be shown, when called as it changes.
    private func selectListed(in items: [FileItem]? = nil) {
        guard let url = selectWhenListed, let item = (items ?? tab.items).first(where: { Self.same($0.url, url) }) else { return }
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
        if let renamed = FileQueue.rename(item.url, to: name, isFolder: item.isBrowsable, failed: { select(whenListed: item.url) }) { select(whenListed: renamed) }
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
        let sources = urls.filter { $0.deletingLastPathComponent().plainPath != folder.plainPath && $0 != folder }
        guard !sources.isEmpty else { return }
        let op = DropRules.operation(sources: sources, folder: folder, mask: [.copy, .move])
        if op == .move { FileQueue.shared.move(sources, to: folder) } else { FileQueue.shared.copy(sources, to: folder) }
    }
}

/// The heading of a group in the grid.
private struct GroupHeading: View {
    let group: ItemGroup
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(group.title).font(.headline)
            Text(group.count, format: .number).font(.subheadline).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct IconCell: View {
    let item: FileItem
    let selected: Bool
    let size: CGFloat
    /// The room for the name in the List view; nil in the grid of icons.
    let listWidth: CGFloat?
    let renaming: Bool
    let onRename: (String?) -> Void
    let onHover: (Bool) -> Void
    @State private var thumbnail: NSImage?
    /// The folder with a look inside, in the grid only.
    @State private var folderPicture: NSImage?
    @ObservedObject private var tint = IconTint.shared
    @ObservedObject private var settings = Settings.shared
    /// BAM-147: the file's own icon, once loaded off the main thread.
    /// With the modification date it was loaded for; an icon of older content is not shown.
    @State private var realIcon: (modified: Date?, generation: Int, image: NSImage)?
    /// Changes when the real icons are forgotten (manual reload): the cell asks again.
    @ObservedObject private var refresh = FileIconsRefresh.shared
    @State private var hovering = false
    @Environment(\.colorSchemeContrast) private var contrast
    /// A tag learned from the file joins the list later (BAM-147); the dot shows then.
    @ObservedObject private var tagStore = TagStore.shared

    /// Never asks the file: the real icon when it is in memory, else the type's.
    private var shownIcon: NSImage {
        guard item.url.isFileURL else { return item.quickIcon }
        if let realIcon, realIcon.modified == item.modified, realIcon.generation == refresh.generation { return item.themedIcon(realIcon.image) }
        if let hit = FileIcons.cached(path: item.url.path, modified: item.modified) { return item.themedIcon(hit) }
        return item.quickIcon
    }

    private var showsFolder: Bool { listWidth == nil && FolderPreview.applies(to: item, size: size) }
    private var shownFolder: NSImage? { showsFolder ? folderPicture ?? FolderPreview.cached(item, size: size) : nil }

    fileprivate func loadRealIcon() async {
        guard item.url.isFileURL else { return }
        if let icon = await FileIcons.real(path: item.url.path, modified: item.modified), !Task.isCancelled { realIcon = (item.modified, refresh.generation, icon) }
    }

    /// Hover uses the same shapes as the selection (a box round the icon, a pill round the
    /// name), only fainter, so the two read as one family.
    private var iconWash: Double {
        selected ? (contrast == .increased ? 0.45 : 0.25) : hovering ? (contrast == .increased ? 0.22 : 0.12) : 0
    }

    private var gridCell: some View {
        VStack(spacing: 4) {
            Image(nsImage: thumbnail ?? shownFolder ?? shownIcon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .padding(4)
                .background(Color.secondary.opacity(iconWash), in: RoundedRectangle(cornerRadius: 8))
            HStack(spacing: 3) {
                ForEach(tagStore.colors(of: item), id: \.self) { color in
                    Circle().fill(Color(nsColor: color)).frame(width: 8, height: 8)
                }
            }
            .frame(height: item.tags.isEmpty ? 0 : 8)
            if renaming {
                RenameField(name: item.name, isFolder: item.isDirectory, done: onRename)
                    .frame(width: max(104, size + 40) - 8)
            } else {
                Text(item.displayName)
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
    }

    /// One line of the List view: the icon, the tag dots, the name.
    private func listCell(_ width: CGFloat) -> some View {
        HStack(spacing: 6) {
            Image(nsImage: thumbnail ?? shownIcon).resizable().aspectRatio(contentMode: .fit).frame(width: size, height: size)
            if renaming {
                RenameField(name: item.name, isFolder: item.isDirectory, alignment: .leading, done: onRename)
            } else {
                ForEach(tagStore.colors(of: item), id: \.self) { color in
                    Circle().fill(Color(nsColor: color)).frame(width: 8, height: 8)
                }
                Text(item.displayName).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(item.isHidden ? .secondary : .primary)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 6)
        .frame(width: size + 6 + width + 24, height: max(22, size + 6), alignment: .leading)
        .background(Color.bambooTint.opacity(selected ? 0.42 : hovering ? 0.16 : 0), in: RoundedRectangle(cornerRadius: 5))
    }

    var body: some View {
        Group { if let listWidth { listCell(listWidth) } else { gridCell } }
        .contentShape(Rectangle())
        .onHover { hovering = $0; onHover($0) }
        // A find of a search below the folder: where it lies.
        .help(item.foundIn ?? "")
        // One element for VoiceOver: the name, its tags, and whether it is selected.
        .accessibilityElement(children: renaming ? .contain : .ignore)
        .accessibilityLabel(item.tags.isEmpty ? item.displayName
            : String(localized: "\(item.displayName), tags: \(item.tags.joined(separator: ", "))", comment: "VoiceOver: a file name, then its tag names"))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .task(id: "\(item.url.absoluteString)#\(Thumbnails.bucket(size))#\(item.modified?.timeIntervalSinceReferenceDate ?? 0)#\(refresh.generation)") {
            // A cancelled load (scrolled away, zoomed) must not blank the thumbnail already shown;
            // a finished load that has no thumbnail (nil) must show the icon again.
            let loaded = await Thumbnails.image(for: item.url, size: size, modified: item.modified, byteSize: item.size)
            if !Task.isCancelled { thumbnail = loaded }
            // A file that got a picture never asks for its icon; one that did not does, now.
            if !item.isDirectory, FileIcons.asksForRealIcon(isDirectory: false, gotPicture: loaded != nil) { await loadRealIcon() }
        }
        // A folder, app or package has no picture to wait for: its own icon at once.
        .task(id: "\(item.url.absoluteString)#\(item.modified?.timeIntervalSinceReferenceDate ?? 0)#\(refresh.generation)") {
            if item.isDirectory { await loadRealIcon() }
        }
        .task(id: showsFolder ? FolderPreview.key(item, size: size) : "") {
            let loaded = showsFolder ? await FolderPreview.image(for: item, size: size) : nil
            if !Task.isCancelled { folderPicture = loaded }
        }
    }
}

/// The name under an icon while it is being renamed. Return renames, Escape cancels, and
/// clicking elsewhere keeps the new name, as in Finder.
private struct RenameField: View {
    let name: String
    let isFolder: Bool
    var alignment: TextAlignment = .center
    let done: (String?) -> Void
    @State private var text = ""
    @State private var selection: TextSelection?
    @State private var finished = false
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text, selection: $selection)
            .textFieldStyle(.roundedBorder)
            .font(.callout)
            .multilineTextAlignment(alignment)
            .focused($focused)
            .onAppear {
                text = name
                // A file's name is selected without its extension, a folder's whole.
                let base = isFolder ? name : NameExtension.stem(name)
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
    /// The keys held when the button went down. The gestures end a moment later, and after a quick ⇧ or
    /// ⌘ click the key could be up again by then: the click selected that one item only.
    private(set) var pressFlags: NSEvent.ModifierFlags = []

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }
    }

    /// Nothing is under the pointer or pressed any more: the folder changed.
    func forget() {
        hovered = nil
        pressed = nil
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        pressed = nil
    }

    private func handle(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            pressFlags = event.modifierFlags
            // Not while a name is being typed: a drag across its letters selects text, and
            // started a drag of the file instead.
            if let item = hovered, let window = event.window, !(window.firstResponder is NSTextView) { pressed = (item, event.locationInWindow, window) } else { pressed = nil }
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
        guard let tab, let view = window.contentView, tab.items.contains(where: { $0.url == item.url }) else { return }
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
                                  contents: file.shownIcon)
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
    /// BAM-147: Quick Look gets a few requests at a time; the others wait here, holding no thread.
    private static let quickLookSlots = AsyncGate(slots: 4)
    private static let requestTimeout: TimeInterval = 20
    private struct RepBox: @unchecked Sendable { let rep: QLThumbnailRepresentation }
    /// The request is only handed to QLThumbnailGenerator (thread-safe) and to its cancel; nothing
    /// here reads or changes it afterwards, so sharing it with the closures below is safe.
    private struct RequestBox: @unchecked Sendable { let request: QLThumbnailGenerator.Request }

    /// Thumbnails are made in a few sizes, so zooming does not ask Quick Look at every step.
    static func bucket(_ size: CGFloat) -> CGFloat { [32, 64, 128, 256].first { $0 >= size } ?? 256 }

    /// `modified`: the file's date from the listing, when the caller has it. Without it the
    /// file is asked, off the main thread (a sleeping share must not stall the window).
    /// `byteSize`: the file's size from the listing, which a phone's thumbnail is looked up by.
    /// `keep`: false for a caller that keeps what it makes of the thumbnail.
    static func image(for url: URL, size: CGFloat = 64, modified: Date? = nil, byteSize: Int64? = nil, keep: Bool = true) async -> NSImage? {
        if url.isMTP { return await phoneImage(for: url, size: size, modified: modified, byteSize: byteSize) }
        // No thumbnails from servers yet: their files show their type's icon.
        guard url.isFileURL else { return nil }
        let side = bucket(size)
        let type = UTType(filenameExtension: url.pathExtension)
        // Text at icon size is an empty white page, and of many small files some came out as
        // pages and some as icons. Up to 64 pt text keeps its type's icon; larger shows the page.
        if side <= 64, type.map({ $0.conforms(to: .text) }) ?? true { return nil }
        var date = modified
        if date == nil {
            date = try? await offMain { try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
        }
        // The date is part of the key, so a file changed on disk gets a new thumbnail.
        let key = "\(url.absoluteString)#\(side)#\(date?.timeIntervalSinceReferenceDate ?? 0)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: side, height: side),
                                                   scale: scale, representationTypes: .thumbnail)
        // BAM-147: in line behind the others; a row that scrolled away leaves the line, or its
        // request is cancelled. A request that never answers (a file on a sleeping share) is
        // cancelled after `requestTimeout`; the slot is freed on every way out (run's defer).
        let rep: QLThumbnailRepresentation
        let boxed = RequestBox(request: request)
        do {
            guard let box = try await quickLookSlots.run({
                try await cancellableJob(timeout: requestTimeout) { (done: @escaping @Sendable (RepBox?) -> Void) in
                    QLThumbnailGenerator.shared.generateBestRepresentation(for: boxed.request) { rep, _ in done(rep.map(RepBox.init)) }
                    return { QLThumbnailGenerator.shared.cancel(boxed.request) }
                }
            }) else { return nil }
            rep = box.rep
        } catch { return nil }
        let image = isPage(type) ? framed(rep.nsImage) : rep.nsImage
        if keep { cache.setObject(image, forKey: key) }
        return image
    }

    /// Pictures on a phone browsed over MTP: the thumbnail the phone keeps (MTPThumbs fetches and
    /// caches its bytes), decoded by the decoder service. Nil (the icon stays) for a file the
    /// phone has no thumbnail for, one that is not a picture, or a row that scrolled away.
    private static var thumbVerdicts = ThumbVerdict()

    private static func phoneImage(for url: URL, size: CGFloat, modified: Date?, byteSize: Int64?) async -> NSImage? {
        guard let serial = url.host, let byteSize, byteSize > 0, MTPThumbKind.of(url.path) != nil else { return nil }
        let side = bucket(size)
        let key = "\(url.absoluteString)#\(side)#\(byteSize)#\(modified?.timeIntervalSinceReferenceDate ?? 0)"
        if let hit = cache.object(forKey: key as NSString) { return hit }
        if thumbVerdicts.giveUp(key) { return nil }
        guard let file = await MTPThumbs.file(serial: serial, path: url.path, size: byteSize, modified: modified),
              !Task.isCancelled else { return nil }
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let pixels = Int(side * scale)
        // BAM-134: through DecoderClient.thumbnail (async line of three, a Dispatch thread for the
        // blocking call). Never offMain: that is the cooperative pool, and a folder of pictures
        // left every thread of it waiting for the decoder.
        guard let verdict = try? await DecoderClient.thumbnail(file, maxPixels: pixels), !Task.isCancelled else { return nil }
        let kind: ThumbVerdict.Kind
        switch verdict {
        case .image: kind = .image
        case .notAPicture: kind = .notAPicture
        case .noAnswer: kind = .noAnswer
        case .unavailable: kind = .unavailable
        }
        // What a result means for the row (counted, file deleted, tried again) is ThumbVerdict's.
        switch thumbVerdicts.decide(key, kind, fileExists: FileManager.default.fileExists(atPath: file.path)) {
        case .deleteFile: try? FileManager.default.removeItem(at: file); return nil
        case .nothing: return nil
        case .use: break
        }
        guard case .image(let cg, _, _) = verdict else { return nil }
        let result = NSImage(cgImage: cg, size: NSSize(width: CGFloat(cg.width) / scale, height: CGFloat(cg.height) / scale))
        cache.setObject(result, forKey: key as NSString)
        return result
    }

    /// Documents, whose thumbnail is a sheet of paper: text, PDF, office files. Not pictures or
    /// films, which fill their thumbnail.
    private static func isPage(_ type: UTType?) -> Bool {
        guard let type else { return true }
        return type.conforms(to: .content) && !type.conforms(to: .image) && !type.conforms(to: .audiovisualContent)
    }

    /// A hairline round a page. Quick Look gives the bare page, white to its edge: on a light
    /// window it could not be told from the background and looked like a missing icon.
    private static func framed(_ page: NSImage) -> NSImage {
        NSImage(size: page.size, flipped: false) { rect in
            page.draw(in: rect)
            NSColor(white: 0.5, alpha: 0.6).setStroke()
            let edge = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
            edge.lineWidth = 1
            edge.stroke()
            return true
        }
    }
}
