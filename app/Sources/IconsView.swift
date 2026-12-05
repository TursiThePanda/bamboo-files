import AppKit
import QuickLookThumbnailing
import SwiftUI

/// Icons with thumbnails, in a grid.
struct IconsView: View {
    @ObservedObject var tab: TabModel
    let window: WindowModel
    let pane: PaneModel
    @State private var anchor: URL?
    @FocusState private var focused: Bool
    @ObservedObject private var settings = Settings.shared

    private var cellWidth: CGFloat { max(104, settings.gridIconSize + 40) }
    private var columns: [GridItem] { [GridItem(.adaptive(minimum: cellWidth, maximum: cellWidth * 1.35), spacing: 8)] }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(tab.items) { item in
                        IconCell(item: item, selected: tab.selection.contains(item.url), size: settings.gridIconSize)
                            .id(item.url)
                            .onTapGesture(count: 2) { tab.open(item) }
                            .simultaneousGesture(TapGesture().onEnded { select(item) })
                            .contextMenu {
                                ActionMenuContent(actions: FileActions.menu(
                                    for: tab.selection.contains(item.url) ? tab.selectedItems : [item],
                                    tab: tab, window: window))
                            }
                            .onDrag { NSItemProvider(object: item.url as NSURL) }
                            .dropDestination(for: URL.self) { urls, _ in
                                guard item.isBrowsable else { return false }
                                drop(urls, into: item.url)
                                return true
                            }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .contentShape(Rectangle())
            .onTapGesture { tab.selection = []; focused = true }
            .contextMenu { ActionMenuContent(actions: FileActions.menu(for: [], tab: tab, window: window)) }
            .dropDestination(for: URL.self) { urls, _ in
                guard !tab.isVirtual else { return false }
                drop(urls, into: tab.url)
                return true
            }
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onChange(of: focused) { _, now in if now { window.focus(pane) } }
            .onKeyPress(.return) { tab.openSelection(); return .handled }
            .onKeyPress(.space) {
                if tab.url.isRemote { RemoteFiles.quickLook(tab.selectedItems) } else { QuickLook.shared.toggle(tab.selectedURLs) }
                return .handled
            }
            .onKeyPress(.delete) { tab.goUp(); return .handled }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                moveSelection(press.key, proxy: proxy)
                return .handled
            }
            .onCopyCommand { tab.selectedURLs.map { NSItemProvider(object: $0 as NSURL) } }
            .onCutCommand {
                Clipboard.cut(tab.selectedURLs)
                return tab.selectedURLs.map { NSItemProvider(object: $0 as NSURL) }
            }
            .onPasteCommand(of: [.fileURL]) { _ in Clipboard.paste(into: tab.url) }
            .onChange(of: tab.renameRequest) { _, url in
                // Icons view renames through a small dialog.
                guard let url else { return }
                tab.renameRequest = nil
                if let name = Alerts.ask(String(localized: "Rename"), value: url.lastPathComponent, button: String(localized: "Rename")),
                   let renamed = FileQueue.rename(url, to: name) {
                    tab.selection = [renamed]
                }
            }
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

    /// Arrow keys: left/right by one, up/down by an estimated row.
    private func moveSelection(_ key: KeyEquivalent, proxy: ScrollViewProxy) {
        guard !tab.items.isEmpty else { return }
        let current = tab.items.firstIndex { tab.selection.contains($0.url) } ?? -1
        let perRow = 6
        var next = current
        switch key {
        case .leftArrow: next -= 1
        case .rightArrow: next += 1
        case .upArrow: next -= perRow
        default: next += perRow
        }
        next = max(0, min(tab.items.count - 1, next))
        let url = tab.items[next].url
        tab.selection = [url]
        anchor = url
        proxy.scrollTo(url)
        QuickLook.shared.update([url])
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
    @State private var thumbnail: NSImage?
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: thumbnail ?? item.icon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .padding(4)
                .background(selected ? Color.secondary.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 8))
            HStack(spacing: 3) {
                ForEach(TagStore.shared.colors(of: item), id: \.self) { color in
                    Circle().fill(Color(nsColor: color)).frame(width: 8, height: 8)
                }
            }
            .frame(height: item.tags.isEmpty ? 0 : 8)
            Text(item.name)
                .font(.callout)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .truncationMode(.middle)
                .padding(.horizontal, 4)
                .foregroundStyle(item.isHidden ? .secondary : .primary)
                .background(selected ? Color.bambooTint.opacity(0.42) : .clear, in: RoundedRectangle(cornerRadius: 4))
        }
        .frame(width: max(104, size + 40), height: size + 56, alignment: .top)
        // The cell under the pointer gets a faint wash, like the sidebar rows and the list.
        .background {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.primary.opacity(hovering && !selected ? 0.07 : 0))
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .task(id: "\(item.url.absoluteString)#\(Thumbnails.bucket(size))#\(item.modified?.timeIntervalSinceReferenceDate ?? 0)") { thumbnail = await Thumbnails.image(for: item.url, size: size) }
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
