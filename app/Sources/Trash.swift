import AppKit
import Combine

/// The user's Trash (~/.Trash): shown in the sidebar, emptied with a confirmation.
///
/// Items trashed on another disk stay on that disk, in its own Trash folder
/// (/Volumes/Stick/.Trashes/501). Finder shows them all as one Trash. Here they count for
/// "is the Trash empty" and Empty Trash removes them too, so the space on a stick comes back;
/// the Trash list itself shows the home Trash only.
@MainActor
final class TrashStore: ObservableObject {
    static let shared = TrashStore()

    let url: URL
    @Published private(set) var isEmpty = true
    /// Without Full Disk Access the Trash cannot be read: Empty Trash stays on and says so.
    @Published private(set) var isReadable = true
    var canEmpty: Bool { !isEmpty || !isReadable }
    private var watcher: DirectoryWatcher?
    /// Counts the looks at the other disks, so a slow one cannot overwrite a newer answer.
    private var look = 0

    private init() {
        url = FileManager.default.urls(for: .trashDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
        refresh()
        watcher = DirectoryWatcher(url: url) { TrashStore.shared.refresh() }
    }

    /// Inside the home Trash or the Trash of another disk. By the path alone: views ask this
    /// while drawing.
    func contains(_ folder: URL) -> Bool {
        let path = folder.plainPath
        if (path + "/").hasPrefix(url.plainPath + "/") { return true }
        // "/.Trashes/501/…" on the start-up disk, "/Volumes/Name/.Trashes/501/…" on another.
        let parts = folder.plainURL.pathComponents
        guard let i = parts.firstIndex(of: ".Trashes"), i + 1 < parts.count, parts[i + 1] == String(getuid()) else { return false }
        return i == 1 || (i == 3 && parts[1] == "Volumes")
    }

    func refresh() {
        let read = try? FileManager.default.contentsOfDirectory(atPath: url.path)
        isReadable = read != nil
        let items = read ?? []
        let homeEmpty = items.allSatisfy { $0 == ".DS_Store" || $0 == ".localized" }
        isEmpty = homeEmpty
        guard homeEmpty else { return }
        // The other disks are asked off the main thread: a share that stopped answering must
        // not hold the window.
        look += 1
        let mine = look, home = url
        Task {
            let others = (try? await offMainBlocking(qos: .utility) { TrashStore.itemsOnOtherDisks(home: home) }) ?? []
            if mine == look, !others.isEmpty { isEmpty = false }
        }
    }

    /// What lies in the Trash folders of the other mounted disks.
    nonisolated static func itemsOnOtherDisks(home: URL) -> [URL] {
        // Each disk is asked on its own and given two seconds: one that has stopped answering is left out,
        // where it used to hold the whole question, and with it Empty Trash (#101). Even the list of disks
        // asks every disk, so when that does not come the mount table is used.
        let volumes = Patience.ask("trash volumes", wait: 2) {
            FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
        } ?? MountTable.list().filter { $0.1.isBrowsable }.map { URL(fileURLWithPath: $0.0, isDirectory: true) }
        var found: [URL] = []
        for volume in volumes {
            found += Patience.ask("trash " + volume.path, wait: 2) { () -> [URL] in
                let fm = FileManager.default
                guard let trash = try? fm.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: volume, create: false),
                      trash.standardizedFileURL.path != home.standardizedFileURL.path,
                      let items = try? fm.contentsOfDirectory(at: trash, includingPropertiesForKeys: nil) else { return [] }
                return items.filter { $0.lastPathComponent != ".DS_Store" && $0.lastPathComponent != ".localized" }
            } ?? []
        }
        return found
    }

    var icon: NSImage {
        NSImage(named: isEmpty ? NSImage.trashEmptyName : NSImage.trashFullName) ?? NSWorkspace.shared.icon(forFile: url.path)
    }

    /// Deletes everything in the Trash after asking. Cannot be undone.
    func empty() {
        let fm = FileManager.default
        let items: [URL]
        do {
            items = try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
                .filter { $0.lastPathComponent != ".DS_Store" && $0.lastPathComponent != ".localized" }
        } catch {
            TrashStore.accessProblem(error)
            return
        }
        let home = url
        Task {
            let others = (try? await offMainBlocking { TrashStore.itemsOnOtherDisks(home: home) }) ?? []
            let all = items + others
            guard !all.isEmpty else { return }
            let alert = NSAlert()
            // No caution icon: emptying the Trash is chosen on purpose (Apple's guidelines use it as
            // the example where the caution symbol does not belong).
            alert.messageText = String(localized: "Empty the Trash?")
            alert.informativeText = String(localized: "\(all.count) items will be deleted for good. This cannot be undone.")
            // They are not in the list on screen, so the count would not add up without a word.
            if !others.isEmpty { alert.informativeText += "\n" + String(localized: "This includes items in the Trash of other disks.") }
            alert.addButton(withTitle: String(localized: "Empty Trash"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            guard DestructiveAsk.confirm(alert) else { return }
            Self.removeForGood(all, done: nil)
        }
    }

    /// Moves items out of the Trash to where Bamboo Files took them from (#23).
    static func putBack(_ urls: [URL]) {
        let undo = FileUndo.current
        Task {
            let results = (try? await offMain { urls.map { (url: $0, result: PutBack.shared.restore($0)) } }) ?? []
            var done: [FileUndo.Step] = [], failed: [String] = []
            for (url, result) in results {
                switch result {
                case .success(let origin): done.append(FileUndo.Step(from: url, to: origin))
                case .failure(let why): failed.append("\(url.lastPathComponent): " + reason(why))
                }
            }
            FileUndo.moved(done, action: String(localized: "Put Back", comment: "Trash: move the item back to where it was"), in: undo)
            TrashStore.shared.refresh()
            if !failed.isEmpty { Alerts.error(String(localized: "Some items could not be put back"), detail: failed.joined(separator: "\n")) }
        }
    }

    private static func reason(_ why: PutBack.Failure) -> String {
        switch why {
        case .unknown: String(localized: "Bamboo Files does not know where it was. It knows that only of items it put in the Trash itself.")
        case .taken: String(localized: "Another item has its name there now.")
        case .folderMissing: String(localized: "The folder it was in no longer exists.")
        case .other(let code): String(cString: strerror(code))
        }
    }

    /// Deletes chosen items inside the Trash for good, after asking.
    static func deletePermanently(_ urls: [URL], stillSame: (@Sendable (URL) -> Bool)? = nil, done: (@MainActor ([URL]) -> Void)? = nil) {
        guard !urls.isEmpty, !MountedDisk.isAmong(urls) else { done?([]); return }
        let alert = NSAlert()
        alert.messageText = urls.count == 1
            ? String(localized: "Delete “\(urls[0].lastPathComponent)” for good?", comment: "%@ is a file name")
            : String(localized: "Delete \(urls.count) items for good?")
        alert.informativeText = String(localized: "This cannot be undone.")
        alert.addButton(withTitle: String(localized: "Delete", comment: "Button that deletes files"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        // Return must not delete what cannot be taken back; Escape cancels; one question at a time.
        guard DestructiveAsk.confirm(alert) else { done?([]); return }
        removeForGood(urls, stillSame: stillSame, done: done)
    }

    /// Deletes off the main thread (a full Trash takes a while), then refreshes the list.
    private static func removeForGood(_ urls: [URL], stillSame: (@Sendable (URL) -> Bool)? = nil, done: (@MainActor ([URL]) -> Void)?) {
        Task.detached(priority: .userInitiated) {
            let (deleted, kept, failedItems) = FileStamp.removeChecked(urls, stillSame: stillSame)
            let failed = failedItems.map { "\($0.url.lastPathComponent): \($0.error.localizedDescription)" }
            await MainActor.run { [failed, deleted, kept] in
                PutBack.shared.forget(deleted)
                done?(deleted)
                TrashStore.shared.refresh()
                FileQueue.reportKept(kept)
                if !failed.isEmpty { Alerts.error(String(localized: "Some items could not be deleted"), detail: failed.joined(separator: "\n")) }
            }
        }
    }

    /// macOS keeps the Trash private: an app needs Full Disk Access to read it.
    static func accessProblem(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Bamboo Files cannot read the Trash.")
        alert.informativeText = String(localized: "macOS lets only apps with Full Disk Access look inside the Trash. Turn it on for Bamboo Files in System Settings > Privacy & Security > Full Disk Access, then open the Trash again.\n\n(\(error.localizedDescription))", comment: "%@ is the system's error message")
        alert.addButton(withTitle: String(localized: "Open System Settings"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        if alert.runModal() == .alertFirstButtonReturn {
            openFullDiskAccessSettings()
        }
    }

    static func openFullDiskAccessSettings() { FileAccess.openSettings() }
}
