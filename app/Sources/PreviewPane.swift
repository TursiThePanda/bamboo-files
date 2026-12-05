import AppKit
import Quartz
import SwiftUI
import UniformTypeIdentifiers

/// The preview pane on the right, like Windows Explorer's (⌥⌘P).
struct PreviewPane: View {
    @ObservedObject var tab: TabModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let item = tab.selectedItems.first {
                if item.url.isFileURL {
                    QLPreview(url: item.url)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    // A server file: its icon; Space shows the full preview after a download.
                    Image(nsImage: item.icon).resizable().aspectRatio(contentMode: .fit)
                        .frame(width: 128, height: 128)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).font(.headline).lineLimit(2)
                    Text(item.kind).foregroundStyle(.secondary)
                    if let size = item.size { Text(Format.size.string(fromByteCount: size)).foregroundStyle(.secondary) }
                    if let date = item.modified { Text("Modified \(Format.date.string(from: date))").foregroundStyle(.secondary) }
                }
                .font(.callout)
                .padding([.horizontal, .bottom], 10)
            } else {
                Text("Select a file to see a preview")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 220, idealWidth: 300)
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
