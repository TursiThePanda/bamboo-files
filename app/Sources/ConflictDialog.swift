import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The two items side by side in the copy conflict dialog: a preview, the size and the date of each,
/// the newer and the larger one marked.
struct ConflictCompareView: View {
    let incoming: ConflictSide
    let existing: ConflictSide
    /// "Copied" or "Moved".
    let incomingTitle: String

    var body: some View {
        let verdict = ConflictVerdict(incoming: incoming, existing: existing)
        VStack(spacing: 6) {
            HStack(alignment: .top, spacing: 12) {
                card(incoming, title: incomingTitle, newer: verdict.newer == .incoming, larger: verdict.larger == .incoming)
                card(existing, title: String(localized: "Existing", comment: "Copy conflict: the item already in the folder"),
                     newer: verdict.newer == .existing, larger: verdict.larger == .existing)
            }
            let same = [verdict.sameSize ? String(localized: "Same size", comment: "Copy conflict: both items are equally large") : nil,
                        verdict.sameDate ? String(localized: "Same date", comment: "Copy conflict: both items were changed at the same time") : nil].compactMap { $0 }
            if !same.isEmpty {
                Text(same.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(width: 360)
    }

    private func card(_ side: ConflictSide, title: String, newer: Bool, larger: Bool) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            ConflictPreview(side: side).frame(width: 72, height: 72)
            if side.isDirectory, let n = side.itemCount {
                if side.partial {
                    Text("more than \(n) items", comment: "Status line: the folder holds more items than were counted.").font(.callout)
                } else {
                    Text("\(n) items", comment: "Status line: the number of items in the folder.").font(.callout)
                }
            }
            line(side.size.map { (side.partial ? "> " : "") + ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) },
                 mark: larger ? String(localized: "Larger", comment: "Copy conflict: mark on the larger item") : nil)
            line(side.modified.map { Format.date.string(from: $0) },
                 mark: newer ? String(localized: "Newer", comment: "Copy conflict: mark on the more recently changed item") : nil)
        }
        .frame(maxWidth: .infinity)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(0.5)))
    }

    private func line(_ text: String?, mark: String?) -> some View {
        HStack(spacing: 4) {
            Text(text ?? "–").font(.callout).monospacedDigit()
            if let mark {
                Text(mark).font(.caption2.bold()).padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(Color.accentColor.opacity(0.25)))
            }
        }
    }

    /// The view as the alert's accessory, as tall as it is.
    @MainActor static func accessory(incoming: ConflictSide, existing: ConflictSide, incomingTitle: String) -> NSView {
        let host = NSHostingView(rootView: ConflictCompareView(incoming: incoming, existing: existing, incomingTitle: incomingTitle).bambooTinted())
        host.frame.size = NSSize(width: 360, height: 1)
        host.frame.size = NSSize(width: 360, height: ceil(host.fittingSize.height))
        return host
    }
}

/// A thumbnail for a local picture or document, else the icon of the type.
private struct ConflictPreview: View {
    let side: ConflictSide
    @State private var image: NSImage?

    var body: some View {
        Image(nsImage: image ?? icon)
            .resizable().scaledToFit()
            .task {
                guard !side.isDirectory, side.url.isFileURL else { return }
                image = await Thumbnails.image(for: side.url, size: 96, modified: side.modified)
            }
    }

    private var icon: NSImage {
        if side.isDirectory { return NSWorkspace.shared.icon(for: .folder) }
        return NSWorkspace.shared.icon(for: UTType(filenameExtension: side.url.pathExtension) ?? .data)
    }
}
