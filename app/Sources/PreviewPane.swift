import AppKit
import Quartz
import SwiftUI
import UniformTypeIdentifiers

/// The preview pane on the right, like Windows Explorer's (⌥⌘P).
struct PreviewPane: View {
    @ObservedObject var tab: TabModel

    var body: some View {
        let selected = tab.selectedItems
        VStack(alignment: .leading, spacing: 0) {
            if let item = selected.first {
                Group {
                    if item.url.isFileURL {
                        QLPreview(url: item.url)
                    } else {
                        // A server file: its icon; Space shows the full preview after a download.
                        Image(nsImage: item.icon).resizable().aspectRatio(contentMode: .fit)
                            .frame(width: 128, height: 128)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 240)
                Divider()
                ScrollView {
                    if selected.count == 1 {
                        InspectorView(item: item, reload: tab.reload)
                    } else {
                        let bytes = selected.compactMap(\.size).reduce(0, +)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(selected.count) items").font(.headline)
                            if bytes > 0 {
                                Text(Format.size.string(fromByteCount: bytes)).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                    }
                }
            } else {
                Text("Select a file to see a preview")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 240, idealWidth: 300)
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
}
