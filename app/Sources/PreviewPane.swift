import AppKit
import Quartz
import SwiftUI
import UniformTypeIdentifiers

/// The preview pane on the right, like Windows Explorer's (⌥⌘P).
struct PreviewPane: View {
    @ObservedObject var tab: TabModel
    /// The height the operations bar takes from the pane.
    var barHeight: CGFloat = 0

    /// The picture gives the bar its room, so that the information under it moves up and the bar does not
    /// cover its last rows. Not below what a folder's icon needs.
    private var pictureHeight: CGFloat { max(152, 240 - barHeight) }

    /// The narrowest the pane gets; PreviewSplit and the window's minimum use the same number.
    static let minWidth: CGFloat = 240

    var body: some View {
        content.frame(minWidth: Self.minWidth, idealWidth: 300)
            // Read again when the folder was listed again: its date and tags may have changed.
            .task(id: FolderRead(url: tab.url, listed: tab.isLoading)) {
                let url = tab.url
                guard url.isFileURL, !tab.isVirtual else { folderRead = nil; return }
                if let item = (try? await VolumeGate.shared.run(on: url) { FileItem(url: url) }), !Task.isCancelled, tab.url == url { folderRead = item }
            }
    }

    /// What the disk says about the tab's folder, read off the main thread.
    @State private var folderRead: FileItem?

    /// Nothing selected: the folder itself, as ⌘I showed it before. Until the disk has answered, and for as
    /// long as a share does not, the folder by its address alone: reading it here held the window (#101).
    private var folder: FileItem? {
        guard tab.url.isFileURL, !tab.isVirtual else { return nil }
        if let folderRead, folderRead.url == tab.url { return folderRead }
        return FileItem(folder: tab.url)
    }

    @ViewBuilder private var content: some View {
        let selected = tab.selectedItems
        VStack(alignment: .leading, spacing: 0) {
            if selected.count > 1 {
                // Several items: no preview of one of them. (The first file's preview stayed
                // above "5 items" when the selection grew from one file.)
                MultiSelectionInfo(items: selected)
            } else if let item = selected.first ?? folder {
                ItemPicture(item: item)
                .frame(maxWidth: .infinity)
                // The same margin as the icon and the text below: a picture ran to the pane's edges.
                .padding(12)
                .frame(height: pictureHeight)
                Divider()
                ScrollView {
                    InspectorView(item: item, reload: tab.reload, isOpenFolder: selected.isEmpty)
                }
            } else {
                Text("Select a file to see a preview")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

/// The big picture of an item: its Quick Look preview, a still of a film or song, or its icon. The
/// preview pane and the last column of the Columns view show it.
struct ItemPicture: View {
    let item: FileItem

    private func bigIcon(_ icon: NSImage) -> some View {
        Image(nsImage: icon).resizable().aspectRatio(contentMode: .fit)
            .frame(width: 128, height: 128)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    var body: some View {
        Group {
            if item.url.isFileURL, !item.isBrowsable, let media = MediaStill.kind(of: item.url) {
                // BAM-150: the icon from memory or the type's at once; the file's own follows.
                LoadedIcon(path: item.url.path, modified: item.modified, themed: false, placeholder: item.quickIcon) { icon in
                    MediaStill(url: item.url, kind: media, icon: icon)
                }
            } else if item.url.isFileURL, !item.isBrowsable {
                QLPreview(url: item.url)
            } else {
                // A folder: its icon in the theme colour (Quick Look draws the system's
                // folder, green beside blue folders in the list).
                // A server file: its icon; Space shows the full preview after a download.
                if item.url.isFileURL {
                    LoadedIcon(path: item.url.path, modified: item.modified, themed: item.isBrowsable, placeholder: item.quickIcon) { icon in
                        if item.isBrowsable { FolderPicture(item: item, icon: icon) { bigIcon($0) } } else { bigIcon(icon) }
                    }
                } else {
                    bigIcon(item.icon)
                }
            }
        }
    }
}

/// A folder with some of its files in it, as Icons shows it (Settings > View > Folder previews); its icon
/// until the preview is made, and when it has none.
private struct FolderPicture<Content: View>: View {
    let item: FileItem
    let icon: NSImage
    @ViewBuilder let content: (NSImage) -> Content

    private static var size: CGFloat { 128 }
    @ObservedObject private var settings = Settings.shared
    @ObservedObject private var tint = IconTint.shared
    /// With what it was made for: the picture of the folder selected before must not stand here.
    @State private var made: (key: String, image: NSImage?)?

    var body: some View {
        let key = FolderPreview.key(item, size: Self.size)
        content((made?.key == key ? made?.image : nil) ?? FolderPreview.cached(item, size: Self.size) ?? icon)
            .task(id: key) {
                let image = await FolderPreview.image(for: item, size: Self.size)
                if !Task.isCancelled { made = (key, image) }
            }
    }
}

/// When the preview pane reads its folder again: another folder, or the same one listed again.
private struct FolderRead: Hashable {
    let url: URL
    let listed: Bool
}

/// Songs and films show a still picture, never a player (BAM-38, David's choice): a film a
/// frame from the sandboxed decoder, a song its cover from Quick Look's thumbnail, else the
/// file's icon. Quick Look's player started playing on a click and loaded every selected film
/// before it showed anything. Space still plays the file in Quick Look.
private struct MediaStill: View {
    enum Kind { case video, audio }

    let url: URL
    let kind: Kind
    let icon: NSImage
    @State private var still: NSImage?

    /// By the name only: asking the file for its type could stall on a sleeping share.
    static func kind(of url: URL) -> Kind? {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return nil }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .audiovisualContent) { return .video }
        return nil
    }

    var body: some View {
        Group {
            if let still {
                Image(nsImage: still).resizable().aspectRatio(contentMode: .fit)
            } else {
                Image(nsImage: icon).resizable().aspectRatio(contentMode: .fit)
                    .frame(width: 128, height: 128)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
        .task(id: url) {
            still = nil
            let picture = await Self.picture(url, kind: kind)
            // offMainBlocking does not stop on cancellation: a film's frame that comes after the
            // selection moved on to a song must not cover the song's picture (BAM-38 review).
            if !Task.isCancelled { still = picture }
        }
    }

    private static func picture(_ url: URL, kind: Kind) async -> NSImage? {
        switch kind {
        case .audio:
            return await Thumbnails.image(for: url, size: 256)
        case .video:
            let hint = UTType(filenameExtension: url.pathExtension)?.identifier ?? "public.movie"
            struct Frame: @unchecked Sendable { let image: CGImage }
            // The decoder waits for another process: on a Dispatch thread, never the cooperative pool.
            guard let frame = try? await offMainBlocking(qos: .userInitiated, {
                DecoderClient.mediaPoster(url, typeHint: hint, maxPixels: 800).map(Frame.init)
            }) else { return nil }
            return NSImage(cgImage: frame.image, size: .zero)
        }
    }
}

private struct QLPreview: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .compact)!
        // Selecting a song or a film only shows it; it plays from the preview's own play
        // button or from Space (Quick Look). With autostarts on, a click on a file played it.
        view.autostarts = false
        view.shouldCloseWithWindow = false
        return view
    }

    func updateNSView(_ view: QLPreviewView, context: Context) {
        if (view.previewItem as? URL) != url { view.previewItem = url as NSURL }
    }

    /// The view does not close with its window (shouldCloseWithWindow), so it is closed here:
    /// that is what lets go of the preview (a film that plays, Quick Look's helper).
    static func dismantleNSView(_ view: QLPreviewView, coordinator: ()) {
        view.close()
    }
}

/// How ⌘I and the Get Info items reach the inspector (the preview pane's lower half).
enum InspectorAccess {
    static var isShown: Bool { UserDefaults.standard.bool(forKey: "showPreview") }

    /// Get Info opens the pane, Hide Info closes it (David, 2026-12-27). Until 0.9.6 ⌘I only flashed
    /// a pane that was open.
    @MainActor static func toggle() { UserDefaults.standard.set(!isShown, forKey: "showPreview") }
    /// What a click does now.
    @MainActor static var title: String {
        isShown ? String(localized: "Hide Info", comment: "Closes the panel with the preview and the details that Get Info opened") : String(localized: "Get Info")
    }
}
