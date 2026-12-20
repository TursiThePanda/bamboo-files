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
        /// The last upload failed. It is not retried by itself (an unreachable server would bring
        /// the error back every few seconds); the next save or opening the file again retries it.
        var unsent = false
    }

    private var watched: [URL: Watched] = [:]
    private var timer: Timer?

    func watch(_ local: URL, remote: URL, serverModified: Date?) {
        guard let (date, size) = Self.stamp(local) else { return }
        if hasUnsentEdits(local) {
            // Opened again while an edit has not reached the server: keep what was known
            // about the server and send the edit now.
            watched[local]?.date = .distantPast
        } else {
            watched[local] = Watched(remote: remote, date: date, size: size, serverModified: serverModified)
        }
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                MainActor.assumeIsolated { RemoteEdits.shared.check() }
            }
        }
    }

    /// The local copy holds changes the server does not have yet: a failed upload, or a save
    /// not sent yet. Such a copy must not be replaced by a fresh download.
    func hasUnsentEdits(_ local: URL) -> Bool {
        guard let entry = watched[local] else { return false }
        if entry.unsent || entry.uploading { return true }
        guard let (date, size) = Self.stamp(local) else { return false }
        return date != entry.date || size != entry.size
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
            var now: Date?
            var checked = true
            do { now = try RemoteSessions.client(for: remote).stat(remote.path).modified } catch { checked = false }
            await MainActor.run { [now, checked] in
                RemoteEdits.shared.upload(local, entry, serverNow: now, checked: checked, date: date, size: size)
            }
        }
    }

    private func upload(_ local: URL, _ entry: Watched, serverNow: Date?, checked: Bool, date: Date, size: Int) {
        let changed = entry.serverModified.flatMap { before in serverNow.map { $0.timeIntervalSince(before) > 2 } } ?? false
        // A check that failed is not "unchanged": the upload could replace someone else's version.
        let unknown = !checked && entry.serverModified != nil
        if changed || unknown {
            let alert = NSAlert()
            if changed {
                alert.messageText = String(localized: "“\(local.lastPathComponent)” changed on the server", comment: "%@ is a file name")
                alert.informativeText = entry.remote.host.map {
                    String(localized: "Someone changed it on \($0) after you opened it here. Uploading your version replaces theirs.", comment: "%@ is a server name")
                } ?? String(localized: "Someone changed it on the server after you opened it here. Uploading your version replaces theirs.")
            } else {
                alert.messageText = String(localized: "Upload “\(local.lastPathComponent)”?", comment: "%@ is a file name")
                alert.informativeText = String(localized: "Bamboo could not check whether the file changed on the server since you opened it. Uploading your version replaces whatever is there now.")
            }
            alert.addButton(withTitle: String(localized: "Upload Mine"))
            alert.addButton(withTitle: String(localized: "Don't Upload"))
            alert.assignKeys(returnButton: nil, cancel: 1)
            guard alert.runModal() == .alertFirstButtonReturn else {
                // Leave it: this save is not sent, the next one asks again. The copy keeps the
                // edit, so opening the file again does not download over it.
                watched[local]?.date = date
                watched[local]?.size = size
                watched[local]?.uploading = false
                watched[local]?.unsent = true
                return
            }
        }
        let folder = entry.remote.deletingLastPathComponent().normalized
        FileQueue.shared.uploadReplacing(local, toFolder: folder) { ok in
            guard RemoteEdits.shared.watched[local] != nil else { return }
            RemoteEdits.shared.watched[local]?.uploading = false
            // Either way this save is dealt with; a failure is remembered, not retried in a loop.
            RemoteEdits.shared.watched[local]?.date = date
            RemoteEdits.shared.watched[local]?.size = size
            RemoteEdits.shared.watched[local]?.unsent = !ok
            guard ok else { return }
            // The server's new date, so the next save does not take our own upload for someone else's.
            Task.detached {
                let fresh = try? RemoteSessions.client(for: entry.remote).stat(entry.remote.path).modified
                await MainActor.run { RemoteEdits.shared.watched[local]?.serverModified = fresh }
            }
        }
    }
}
