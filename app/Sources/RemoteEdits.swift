import AppKit

/// Server files opened in another app are edited in Bamboo's local copy (RemoteFiles.cacheURL).
/// Bamboo looks at those copies every second; when one is saved, it goes back to the server
/// through the copy queue, so the upload shows in the operations bar like any other.
///
/// Polling rather than a file watcher: editors save by writing a new file and renaming it over
/// the old one, which a watcher on the file itself loses. A second is quick enough for "I saved,
/// now I reload the page", and a handful of stat calls a second costs nothing.
@MainActor
final class RemoteEdits {
    static let shared = RemoteEdits()

    private struct Watched {
        let remote: URL
        /// The local copy's date and size when it last matched the server.
        var date: Date
        var size: Int
        /// The server file's date when it last matched the local copy; nil if the server gives none.
        var serverModified: Date?
        var uploading = false
    }

    private var watched: [URL: Watched] = [:]
    private var timer: Timer?

    func watch(_ local: URL, remote: URL, serverModified: Date?) {
        guard let (date, size) = Self.stamp(local) else { return }
        watched[local] = Watched(remote: remote, date: date, size: size, serverModified: serverModified)
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                MainActor.assumeIsolated { RemoteEdits.shared.check() }
            }
        }
    }

    private static func stamp(_ url: URL) -> (Date, Int)? {
        guard let v = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let date = v.contentModificationDate else { return nil }
        return (date, v.fileSize ?? 0)
    }

    private func check() {
        guard Settings.shared.uploadEditedFiles else { return }
        for (local, entry) in watched where !entry.uploading {
            // Gone from the cache (cleared, or replaced by a fresh download being written): stop.
            guard let (date, size) = Self.stamp(local) else { watched[local] = nil; continue }
            guard date != entry.date || size != entry.size else { continue }
            // Wait until the app has finished writing.
            guard Date().timeIntervalSince(date) > 0.8 else { continue }
            watched[local]?.uploading = true
            send(local, entry, date: date, size: size)
        }
        if watched.isEmpty { timer?.invalidate(); timer = nil }
    }

    private func send(_ local: URL, _ entry: Watched, date: Date, size: Int) {
        let remote = entry.remote
        Task.detached {
            // Has someone else changed the file on the server since it was opened here?
            let now = try? RemoteSessions.client(for: remote).stat(remote.path).modified
            await MainActor.run {
                RemoteEdits.shared.upload(local, entry, serverNow: now, date: date, size: size)
            }
        }
    }

    private func upload(_ local: URL, _ entry: Watched, serverNow: Date?, date: Date, size: Int) {
        if let before = entry.serverModified, let now = serverNow, now.timeIntervalSince(before) > 2 {
            let alert = NSAlert()
            alert.messageText = String(localized: "“\(local.lastPathComponent)” changed on the server", comment: "%@ is a file name")
            alert.informativeText = entry.remote.host.map {
                String(localized: "Someone changed it on \($0) after you opened it here. Uploading your version replaces theirs.", comment: "%@ is a server name")
            } ?? String(localized: "Someone changed it on the server after you opened it here. Uploading your version replaces theirs.")
            alert.addButton(withTitle: String(localized: "Upload Mine"))
            alert.addButton(withTitle: String(localized: "Don't Upload"))
            guard alert.runModal() == .alertFirstButtonReturn else {
                // Leave it: this save is not sent, the next one asks again.
                watched[local]?.date = date
                watched[local]?.size = size
                watched[local]?.uploading = false
                return
            }
        }
        let folder = entry.remote.deletingLastPathComponent().normalized
        FileQueue.shared.uploadReplacing(local, toFolder: folder) { ok in
            guard RemoteEdits.shared.watched[local] != nil else { return }
            RemoteEdits.shared.watched[local]?.uploading = false
            guard ok else { return }
            RemoteEdits.shared.watched[local]?.date = date
            RemoteEdits.shared.watched[local]?.size = size
            // The server's new date, so the next save does not take our own upload for someone else's.
            Task.detached {
                let fresh = try? RemoteSessions.client(for: entry.remote).stat(entry.remote.path).modified
                await MainActor.run { RemoteEdits.shared.watched[local]?.serverModified = fresh }
            }
        }
    }
}
