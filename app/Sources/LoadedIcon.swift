import AppKit
import SwiftUI

/// BAM-150: the icon of a path for a view that must not ask the disk while it is drawn (the
/// preview pane, tabs, the sidebar). `placeholder` is shown at once (or the real icon, when it is
/// in memory); the real one is loaded by `FileIcons.real`, off the main thread and on the line of
/// its place, so a sleeping disk holds up only its own icon. A manual reload (FileIcons.forgetReal)
/// loads it again. Without a date (`modified == nil`) a cached icon shows at once and is asked
/// again once when the view shows the path (a Finder change of colour or icon is not missed). An answer is used only while the view still shows the path it was asked for.
struct LoadedIcon<Content: View>: View {
    let path: String
    let modified: Date?
    /// True: folder colour (a folder item); false: as it is; nil: by the path itself, a package
    /// (app, bundle) as it is and any other folder in the folder colour (FolderIcon.icon).
    let themed: Bool?
    let placeholder: NSImage
    @ViewBuilder let content: (NSImage) -> Content

    @ObservedObject private var refresh = FileIconsRefresh.shared
    /// Redraws a folder icon when the highlight colour changes.
    @ObservedObject private var tint = IconTint.shared
    @State private var loaded: Loaded?

    private struct Loaded { let key: String; let image: NSImage; let isPackage: Bool }

    /// What the answer is for: a new path, date or reload makes an older answer useless.
    private var key: String { "\(path)#\(modified?.timeIntervalSinceReferenceDate ?? 0)#\(refresh.generation)" }

    private func shown(_ image: NSImage, isPackage: Bool?) -> NSImage {
        guard let themed else { return isPackage == false ? FolderIcon.themed(image) : image }
        return themed ? FolderIcon.themed(image) : image
    }

    private var current: NSImage {
        if let loaded, loaded.key == key { return shown(loaded.image, isPackage: loaded.isPackage) }
        if let hit = FileIcons.cached(path: path, modified: modified) {
            let package = FileIcons.cachedIsPackage(path: path, modified: modified)
            if themed != nil || package != nil { return shown(hit, isPackage: package) }
        }
        return placeholder
    }

    var body: some View {
        let asked = key
        content(current)
            .task(id: asked) {
                let wantsPackage = themed == nil
                guard let image = await FileIcons.real(path: path, modified: modified, withPackageFlag: wantsPackage, refresh: modified == nil),
                      !Task.isCancelled else { return }
                let package = FileIcons.cachedIsPackage(path: path, modified: modified) ?? false
                loaded = Loaded(key: asked, image: image, isPackage: package)
            }
    }
}
