import SwiftUI

/// Settings: the thumbnails of phone pictures kept on this Mac (MTPThumbs, PhoneThumbCache).
struct PhoneThumbnailSettings: View {
    @State private var bytes: Int64?

    var body: some View {
        Section("Phone thumbnails") {
            LabeledContent("Kept on this Mac") {
                HStack(spacing: 8) {
                    Text(bytes.map { Format.size.string(fromByteCount: $0) } ?? "…").foregroundStyle(.secondary)
                    Button("Delete Phone Thumbnails") {
                        bytes = nil
                        Task {
                            _ = try? await offMain { PhoneThumbCache.removeAll() }
                            bytes = await measure()
                        }
                    }
                    .disabled(bytes == 0)
                }
            }
            Text("The small pictures a phone sends for its photos are kept here, up to 200 MB, so a folder opens faster the next time. They show what is in your photos: delete them here whenever you like.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .task { bytes = await measure() }
    }

    private func measure() async -> Int64 { (try? await offMain { PhoneThumbCache.totalBytes() }) ?? 0 }
}
