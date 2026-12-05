import AppKit
import Combine

/// The user's Trash (~/.Trash): shown in the sidebar, emptied with a confirmation.
@MainActor
final class TrashStore: ObservableObject {
    static let shared = TrashStore()

    let url: URL
    @Published private(set) var isEmpty = true
    private var watcher: DirectoryWatcher?

    private init() {
        url = FileManager.default.urls(for: .trashDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
        refresh()
        watcher = DirectoryWatcher(url: url) { TrashStore.shared.refresh() }
    }

    func contains(_ folder: URL) -> Bool {
        (folder.standardizedFileURL.path + "/").hasPrefix(url.standardizedFileURL.path + "/")
    }

    func refresh() {
        let items = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        isEmpty = items.allSatisfy { $0 == ".DS_Store" || $0 == ".localized" }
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
        guard !items.isEmpty else { return }
        let alert = NSAlert()
        // No caution icon: emptying the Trash is chosen on purpose (Apple's guidelines use it as
        // the example where the caution symbol does not belong).
        alert.messageText = "Empty the Trash?"
        alert.informativeText = "\(items.count == 1 ? "1 item" : "\(items.count) items") will be deleted for good. This cannot be undone."
        alert.addButton(withTitle: "Empty Trash")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Self.removeForGood(items)
        refresh()
    }

    /// Deletes chosen items inside the Trash for good, after asking.
    static func deletePermanently(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let alert = NSAlert()
        alert.alertStyle = .critical
        let what = urls.count == 1 ? "“\(urls[0].lastPathComponent)”" : "\(urls.count) items"
        alert.messageText = "Delete \(what) for good?"
        alert.informativeText = "This cannot be undone."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        removeForGood(urls)
        TrashStore.shared.refresh()
    }

    private static func removeForGood(_ urls: [URL]) {
        var failed: [String] = []
        for item in urls {
            do { try FileManager.default.removeItem(at: item) } catch { failed.append("\(item.lastPathComponent): \(error.localizedDescription)") }
        }
        if !failed.isEmpty { Alerts.error("Some items could not be deleted", detail: failed.joined(separator: "\n")) }
    }

    /// macOS keeps the Trash private: an app needs Full Disk Access to read it.
    static func accessProblem(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "Bamboo cannot read the Trash."
        alert.informativeText = "macOS lets only apps with Full Disk Access look inside the Trash. Turn it on for Bamboo in System Settings > Privacy & Security > Full Disk Access, then open the Trash again.\n\n(\(error.localizedDescription))"
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            openFullDiskAccessSettings()
        }
    }

    static func openFullDiskAccessSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
    }
}
