import AppKit
import SwiftUI

/// Jobs in the copy queue, shown at the bottom of the window while they run.
struct OperationsBar: View {
    @ObservedObject private var queue = FileQueue.shared

    var body: some View {
        let jobs = queue.jobs
        if !jobs.isEmpty {
            VStack(spacing: 0) {
                Divider()
                ForEach(jobs) { job in JobRow(job: job) }
            }
            .background(.bar)
        }
    }
}

private struct JobRow: View {
    @ObservedObject var job: FileJob

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(job.title).font(.callout).lineLimit(1)
                switch job.state {
                case .waiting: Text("Waiting").font(.caption).foregroundStyle(.secondary)
                case .done: Text("Done").font(.caption).foregroundStyle(.green)
                case .cancelled: Text("Cancelled").font(.caption).foregroundStyle(.secondary)
                case .failed(let message): Text(message).font(.caption).foregroundStyle(.red).lineLimit(2)
                case .running, .paused:
                    // Before the files are counted, or for one item, there is no part to show.
                    if job.kind == .delete, job.totalItems <= 1 { ProgressView().progressViewStyle(.linear) } else { ProgressView(value: job.fraction) }
                    Text(detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            if !job.isFinished {
                if job.canPause {
                    Button { FileQueue.shared.setPaused(job, job.state != .paused) } label: {
                        Image(systemName: job.state == .paused ? "play.fill" : "pause.fill")
                            .accessibilityLabel(job.state == .paused ? String(localized: "Resume") : String(localized: "Pause"))
                    }
                        .help(job.state == .paused ? "Resume" : "Pause")
                }
                if job.canCancel {
                    Button { FileQueue.shared.cancel(job) } label: {
                        Image(systemName: "xmark.circle.fill").accessibilityLabel(String(localized: "Cancel"))
                    }
                        .help("Cancel")
                }
            } else {
                Button { FileQueue.shared.remove(job) } label: {
                    Image(systemName: "xmark").accessibilityLabel(String(localized: "Remove from the list"))
                }.help("Remove from the list")
            }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private var detail: String {
        var parts: [String] = []
        if job.kind == .delete, job.totalItems == 0, job.doneItems > 0 {
            parts.append(String(localized: "\(job.doneItems) items", comment: "Status line: the number of items in the folder."))
        } else if job.totalBytes > 0 || job.totalItems > 1 {
            let done = job.kind == .delete ? job.doneItems.formatted() : Format.size.string(fromByteCount: job.doneBytes)
            let total = job.kind == .delete ? job.totalItems.formatted() : Format.size.string(fromByteCount: job.totalBytes)
            parts.append(String(localized: "\(done) of \(total)", comment: "Copy progress: bytes done of bytes in total, e.g. 1.2 GB of 4 GB."))
        }
        if job.bytesPerSecond > 0 { parts.append(String(localized: "\(Format.size.string(fromByteCount: Int64(job.bytesPerSecond)))/s", comment: "Copy speed, e.g. 50 MB/s.")) }
        if job.bytesPerSecond > 0, job.totalBytes > job.doneBytes {
            let seconds = Double(job.totalBytes - job.doneBytes) / job.bytesPerSecond
            parts.append(String(localized: "about \(Self.duration.string(from: seconds) ?? "") left", comment: "Time left for a copy, e.g. about 2m 10s left."))
        }
        if job.state == .paused { parts.append(String(localized: "paused", comment: "A copy job's state in its progress line.")) }
        if !job.currentName.isEmpty { parts.append(job.currentName) }
        return parts.joined(separator: " · ")
    }

    private static let duration: DateComponentsFormatter = {
        let f = DateComponentsFormatter()
        f.unitsStyle = .abbreviated
        f.allowedUnits = [.hour, .minute, .second]
        f.maximumUnitCount = 2
        return f
    }()
}
