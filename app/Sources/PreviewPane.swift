import AppKit
import Quartz
import SwiftUI
import UniformTypeIdentifiers

/// The preview pane on the right, like Windows Explorer's (⌥⌘P).
struct PreviewPane: View {
    @ObservedObject var tab: TabModel

    /// The narrowest the pane gets; PreviewSplit and the window's minimum use the same number.
    static let minWidth: CGFloat = 240

    /// Get Info's flash when ⌘I is pressed with the pane already there.
    @State private var flash = false

    var body: some View {
        content.frame(minWidth: Self.minWidth, idealWidth: 300)
            .overlay {
                RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 3)
                    .opacity(flash ? 1 : 0).allowsHitTesting(false)
            }
            .onReceive(NotificationCenter.default.publisher(for: .revealInspector)) { _ in
                flash = true
                withAnimation(.easeOut(duration: 0.9).delay(0.3)) { flash = false }
                AccessibilityNotification.Announcement(String(localized: "Inspector")).post()
            }
    }

    /// Nothing selected: the folder itself, as ⌘I showed it before.
    private var folder: FileItem? {
        tab.url.isFileURL && !tab.isVirtual ? FileItem(url: tab.url) : nil
    }

    @ViewBuilder private var content: some View {
        let selected = tab.selectedItems
        VStack(alignment: .leading, spacing: 0) {
            if selected.count > 1 {
                // Several items: no preview of one of them. (The first file's preview stayed
                // above "5 items" when the selection grew from one file.)
                MultiSelectionInfo(items: selected)
            } else if let item = selected.first ?? folder {
                Group {
                    if item.url.isFileURL, !item.isBrowsable {
                        QLPreview(url: item.url)
                    } else {
                        // A folder: its icon in the theme colour (Quick Look draws the system's
                        // folder, green beside blue folders in the list).
                        // A server file: its icon; Space shows the full preview after a download.
                        Image(nsImage: item.icon).resizable().aspectRatio(contentMode: .fit)
                            .frame(width: 128, height: 128)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity)
                // The same margin as the icon and the text below: a picture ran to the pane's edges.
                .padding(12)
                .frame(height: 240)
                Divider()
                ScrollView {
                    InspectorView(item: item, reload: tab.reload)
                }
            } else {
                Text("Select a file to see a preview")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

private struct QLPreview: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .compact)!
        view.autostarts = true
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

    /// Shows the pane; when it is already there, makes it flash so the eye finds it.
    @MainActor static func show() {
        if isShown {
            NotificationCenter.default.post(name: .revealInspector, object: nil)
        } else {
            UserDefaults.standard.set(true, forKey: "showPreview")
        }
    }
}
