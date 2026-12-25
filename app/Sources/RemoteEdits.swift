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
        var opened = Date()
        /// Brought back from an earlier run with changes in it, and not opened since: the person was
        /// asked about it at the start.
        var restored = false
        /// Opened in this run: looked at for as long as Bamboo runs.
        var openedNow = false
    }

    /// By the path of the local copy. Every change is saved at once, so that a quit or a crash
    /// loses no edit (#61).
    private var watched: [String: Watched] = [:] { didSet { save() } }
    private var saved: [EditRecord] = []
    private var timer: Timer?
    private let copies = UnsentCopies.standard
    /// Local copies that were not there at the last look. Some apps save by deleting the file and
    /// moving the new one in, so only a copy that is missing twice in a row is gone.
    private var missing: Set<String> = []

    private init() {
        saved = EditRecords.load()
        for record in saved {
            guard let remote = URL(string: record.remote) else { continue }
            var entry = Watched(remote: remote, date: record.date, size: record.size, serverModified: record.serverModified, opened: record.opened)
            let local = URL(fileURLWithPath: record.local)
            // The cache was cleared while an edit waited: its second copy takes the place.
            _ = copies.restore(local)
            let now = Self.stamp(local)
            switch EditRecords.state(record, now: now.map { (date: $0.0, size: $0.1) }) {
            case .gone:
                // The second copy could not be put back (a full disk): it stays the person's edit,
                // and is tried again every second.
                guard copies.exists(local) else { continue }
                if let kept = copies.place(of: local).flatMap(Self.stamp) {
                    if !record.unsent, !Self.differs(kept.0, kept.1, entry) {
                        // The server has this one: Bamboo quit before the second copy was dropped.
                        copies.drop(local)
                        continue
                    }
                    (entry.date, entry.size) = kept
                }
                entry.unsent = true
                entry.restored = true
            case .clean: break
            case .changed:
                // Not sent by itself: the person is asked first (`offerUnsent`).
                if let now { (entry.date, entry.size) = now }
                entry.unsent = true
                entry.restored = true
            }
            watched[record.local] = entry
        }
        save()   // didSet does not run in init
    }

    private func save() {
        let records = watched.compactMap { path, entry -> EditRecord? in
            // The address is put together again without a password.
            guard let address = RemoteTarget(entry.remote)?.url(path: entry.remote.path).absoluteString else { return nil }
            return EditRecord(local: path, remote: address, date: entry.date, size: entry.size, serverModified: entry.serverModified,
                              unsent: entry.unsent || entry.uploading, opened: entry.opened)
        }.sorted { $0.local < $1.local }
        guard records != saved else { return }
        saved = records
        EditRecords.save(records)
    }

    /// At the start: goes on watching what was open, and asks about edits that never reached the server.
    func start() {
        startTimer()
        guard Settings.shared.uploadEditedFiles else { return }
        let waiting = watched.filter(\.value.restored)
        guard !waiting.isEmpty else { return }
        let names = waiting.keys.map { ($0 as NSString).lastPathComponent }.sorted()
        let alert = NSAlert()
        alert.messageText = names.count == 1
            ? String(localized: "Upload your changes to “\(names[0])”?", comment: "%@ is a file name")
            : String(localized: "Upload your changes to \(names.count) files?")
        alert.informativeText = (names.count == 1 ? "" : SourceItems.names(names) + "\n\n")
            + String(localized: "The changes were saved on this Mac but did not reach the server. Until they do, your version is kept here.")
        alert.addButton(withTitle: String(localized: "Upload", comment: "Button: send edited files to the server"))
        alert.addButton(withTitle: String(localized: "Later", comment: "Button: do not upload now"))
        // The way out when the file or the server is gone for good.
        alert.addButton(withTitle: String(localized: "Move to Trash"))
        alert.assignKeys(returnButton: 0, cancel: 1)
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            for path in waiting.keys {
                watched[path]?.date = .distantPast
                watched[path]?.openedNow = true
            }
        case .alertThirdButtonReturn: for path in waiting.keys { _ = discard(URL(fileURLWithPath: path)) }
        default: break
        }
    }

    /// Gives an edit up: the local copy goes to the Trash.
    private func discard(_ local: URL) -> Bool {
        // Only the second copy is left when the first one could not be put back.
        let edit = Self.stamp(local) == nil ? copies.place(of: local) ?? local : local
        do { try FileManager.default.trashItem(at: edit, resultingItemURL: nil) } catch {
            Alerts.error(String(localized: "Could not move \(local.lastPathComponent) to the Trash", comment: "%@ is a file name"), error)
            return false
        }
        watched[local.path] = nil
        copies.drop(local)
        return true
    }

    /// A fresh download takes the place of the local copy (nil: it failed). False when there is no
    /// copy to open. An edit saved while it was on its way stays, and goes to the server as usual.
    func replaceCopy(_ local: URL, with fresh: URL?, serverModified: Date?) -> Bool {
        guard let fresh else { return false }
        if hasUnsentEdits(local) { return Self.stamp(local) != nil || copies.restore(local) }
        do {
            if Self.stamp(local) != nil { try FileManager.default.removeItem(at: local) }
            try FileManager.default.moveItem(at: fresh, to: local)
        } catch { return false }
        // Still open in an app, perhaps: its next save must be seen.
        if var entry = watched[local.path], let (date, size) = Self.stamp(local) {
            (entry.date, entry.size, entry.serverModified) = (date, size, serverModified)
            watched[local.path] = entry
        }
        return true
    }

    /// Local copies with changes, or that an app may still have open.
    var copiesInUse: Set<String> {
        Set(watched.filter { path, entry in
            entry.openedNow || Date().timeIntervalSince(entry.opened) < EditRecords.watchFor || hasUnsentEdits(URL(fileURLWithPath: path))
        }.keys)
    }

    /// Files edited in this run whose changes the server does not have.
    var unsentNames: [String] {
        guard Settings.shared.uploadEditedFiles else { return [] }
        return watched.filter { !$0.value.restored && hasUnsentEdits(URL(fileURLWithPath: $0.key)) }
            .map { ($0.key as NSString).lastPathComponent }.sorted()
    }

    /// Opening a file again whose edits will not go to the server by themselves: the person chooses
    /// between the two versions. False: do not open it. The local copy goes to the Trash when the
    /// server's version is wanted.
    func settleBeforeOpening(_ local: URL) -> Bool {
        if !bringBack(local) {
            // Nothing to open, and a download would take the place of the edit.
            Alerts.error(String(localized: "“\(local.lastPathComponent)” has changes that are not on the server", comment: "%@ is a file name"),
                         CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: local.path]))
            return false
        }
        guard let entry = watched[local.path], !entry.uploading, hasUnsentEdits(local),
              entry.unsent || !Settings.shared.uploadEditedFiles else { return true }
        let alert = NSAlert()
        alert.messageText = String(localized: "“\(local.lastPathComponent)” has changes that are not on the server", comment: "%@ is a file name")
        alert.informativeText = Settings.shared.uploadEditedFiles
            ? String(localized: "Open your version and upload it, or open the one on the server? Your version then goes to the Trash.")
            : String(localized: "Open your version, or the one on the server? Your version then goes to the Trash.")
        alert.addButton(withTitle: String(localized: "Open Mine", comment: "Button: open the edited local copy of a server file"))
        alert.addButton(withTitle: String(localized: "Open the Server's", comment: "Button: open the server's version of a file"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.assignKeys(returnButton: 0, cancel: 2)
        switch alert.runModal() {
        case .alertFirstButtonReturn: return true
        case .alertSecondButtonReturn: return discard(local)
        default: return false
        }
    }

    func watch(_ local: URL, remote: URL, serverModified: Date?) {
        guard let (date, size) = Self.stamp(local) else { return }
        if hasUnsentEdits(local) {
            // Opened again while an edit has not reached the server: keep what was known
            // about the server and send the edit now.
            watched[local.path]?.date = .distantPast
            watched[local.path]?.opened = Date()
            watched[local.path]?.openedNow = true
            watched[local.path]?.restored = false
        } else {
            watched[local.path] = Watched(remote: remote, date: date, size: size, serverModified: serverModified, openedNow: true)
        }
        startTimer()
    }

    private func startTimer() {
        if timer == nil, !watched.isEmpty {
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                MainActor.assumeIsolated { RemoteEdits.shared.check() }
            }
        }
    }

    /// Puts an edit back whose local copy is gone. False: there is one, and it could not be put back.
    func bringBack(_ local: URL) -> Bool {
        guard watched[local.path] != nil, Self.stamp(local) == nil, copies.exists(local) else { return true }
        return copies.restore(local)
    }

    /// The local copy holds changes the server does not have yet: a failed upload, or a save
    /// not sent yet. Such a copy must not be replaced by a fresh download.
    func hasUnsentEdits(_ local: URL) -> Bool {
        guard let entry = watched[local.path] else { return false }
        if entry.uploading { return true }
        // Gone from the cache, but its second copy is there: still an edit.
        guard let (date, size) = Self.stamp(local) else { return copies.exists(local) }
        return entry.unsent || Self.differs(date, size, entry)
    }

    private static func differs(_ date: Date, _ size: Int, _ entry: Watched) -> Bool {
        abs(date.timeIntervalSince(entry.date)) >= 0.001 || size != entry.size
    }

    private static func stamp(_ url: URL) -> (Date, Int)? {
        var url = url
        url.removeAllCachedResourceValues()
        guard let v = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let date = v.contentModificationDate else { return nil }
        return (date, v.fileSize ?? 0)
    }

    /// Keeps a second copy of every edit the server does not have, outside the cache that macOS may
    /// clear, and puts it back when the first one is gone (#77).
    private func protect() {
        for path in watched.keys {
            let local = URL(fileURLWithPath: path)
            guard let (date, _) = Self.stamp(local) else {
                if !missing.insert(path).inserted, copies.restore(local) { missing.remove(path) }
                continue
            }
            missing.remove(path)
            if !hasUnsentEdits(local) { copies.drop(local); continue }
            // Wait until the app has finished writing. A copy that fails is tried again in a second.
            if Date().timeIntervalSince(date) > 0.8 { try? copies.keep(local) }
        }
    }

    private func check() {
        let before = missing
        protect()
        guard Settings.shared.uploadEditedFiles else { return }
        for (path, entry) in watched where !entry.uploading
            && (entry.openedNow || Date().timeIntervalSince(entry.opened) < EditRecords.watchFor) {
            let local = URL(fileURLWithPath: path)
            guard let (date, size) = Self.stamp(local) else {
                // Gone from the cache: stop, unless there is an edit whose second copy could not be
                // put back yet. Forgetting that one would lose it.
                if before.contains(path), !copies.exists(local) { watched[path] = nil; missing.remove(path) }
                continue
            }
            guard Self.differs(date, size, entry) else { continue }
            // Wait until the app has finished writing.
            guard Date().timeIntervalSince(date) > 0.8 else { continue }
            watched[path]?.uploading = true
            send(local, entry, date: date, size: size)
        }
        if watched.isEmpty { timer?.invalidate(); timer = nil }
    }

    private func send(_ local: URL, _ entry: Watched, date: Date, size: Int) {
        let remote = entry.remote
        Task {
            // Has someone else changed the file on the server since it was opened here?
            var now: Date?
            var checked = true
            do { now = try await offMainBlocking { try RemoteSessions.client(for: remote).stat(remote.path).modified } } catch { checked = false }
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
                watched[local.path]?.date = date
                watched[local.path]?.size = size
                watched[local.path]?.uploading = false
                watched[local.path]?.unsent = true
                return
            }
        }
        let folder = entry.remote.deletingLastPathComponent().normalized
        FileQueue.shared.uploadReplacing(local, toFolder: folder) { ok in
            guard RemoteEdits.shared.watched[local.path] != nil else { return }
            RemoteEdits.shared.watched[local.path]?.uploading = false
            // Either way this save is dealt with; a failure is remembered, not retried in a loop.
            RemoteEdits.shared.watched[local.path]?.date = date
            RemoteEdits.shared.watched[local.path]?.size = size
            RemoteEdits.shared.watched[local.path]?.unsent = !ok
            if ok { RemoteEdits.shared.watched[local.path]?.restored = false }
            guard ok else { return }
            // The server's new date, so the next save does not take our own upload for someone else's.
            Task {
                let fresh = try? await offMainBlocking { try RemoteSessions.client(for: entry.remote).stat(entry.remote.path).modified }
                await MainActor.run { RemoteEdits.shared.watched[local.path]?.serverModified = fresh }
            }
        }
    }
}
