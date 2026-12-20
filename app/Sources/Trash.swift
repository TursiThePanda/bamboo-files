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
        let path = folder.standardizedFileURL.path
        if (path + "/").hasPrefix(url.standardizedFileURL.path + "/") { return true }
        // "/.Trashes/501/…" on the start-up disk, "/Volumes/Name/.Trashes/501/…" on another.
        let parts = folder.standardizedFileURL.pathComponents
        guard let i = parts.firstIndex(of: ".Trashes"), i + 1 < parts.count, parts[i + 1] == String(getuid()) else { return false }
        return i == 1 || (i == 3 && parts[1] == "Volumes")
    }

    func refresh() {
        let items = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        let homeEmpty = items.allSatisfy { $0 == ".DS_Store" || $0 == ".localized" }
        isEmpty = homeEmpty
        guard homeEmpty else { return }
        // The other disks are asked off the main thread: a share that stopped answering must
        // not hold the window.
        look += 1
        let mine = look, home = url
        Task {
            let others = (try? await offMain(priority: .utility) { TrashStore.itemsOnOtherDisks(home: home) }) ?? []
            if mine == look, !others.isEmpty { isEmpty = false }
        }
    }

    /// What lies in the Trash folders of the other mounted disks.
    nonisolated static func itemsOnOtherDisks(home: URL) -> [URL] {
        let fm = FileManager.default
        var found: [URL] = []
        for volume in fm.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? [] {
            guard let trash = try? fm.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: volume, create: false),
                  trash.standardizedFileURL.path != home.standardizedFileURL.path,
                  let items = try? fm.contentsOfDirectory(at: trash, includingPropertiesForKeys: nil) else { continue }
            found += items.filter { $0.lastPathComponent != ".DS_Store" && $0.lastPathComponent != ".localized" }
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
            let others = (try? await offMain { TrashStore.itemsOnOtherDisks(home: home) }) ?? []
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
            alert.assignKeys(returnButton: nil, cancel: 1)
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            Self.removeForGood(all, done: nil)
        }
    }

    /// Deletes chosen items inside the Trash for good, after asking.
    static func deletePermanently(_ urls: [URL], done: (@MainActor ([URL]) -> Void)? = nil) {
        guard !urls.isEmpty else { done?([]); return }
        let alert = NSAlert()
        alert.messageText = urls.count == 1
            ? String(localized: "Delete “\(urls[0].lastPathComponent)” for good?", comment: "%@ is a file name")
            : String(localized: "Delete \(urls.count) items for good?")
        alert.informativeText = String(localized: "This cannot be undone.")
        alert.addButton(withTitle: String(localized: "Delete", comment: "Button that deletes files"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        // Return must not delete what cannot be taken back; Escape cancels.
        alert.assignKeys(returnButton: nil, cancel: 1)
        guard alert.runModal() == .alertFirstButtonReturn else { done?([]); return }
        removeForGood(urls, done: done)
    }

    /// Deletes off the main thread (a full Trash takes a while), then refreshes the list.
    private static func removeForGood(_ urls: [URL], done: (@MainActor ([URL]) -> Void)?) {
        Task.detached(priority: .userInitiated) {
            var failed: [String] = []
            var deleted: [URL] = []
            for item in urls {
                do { try FileManager.default.removeItem(at: item); deleted.append(item) } catch { failed.append("\(item.lastPathComponent): \(error.localizedDescription)") }
            }
            await MainActor.run { [failed, deleted] in
                done?(deleted)
                TrashStore.shared.refresh()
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
