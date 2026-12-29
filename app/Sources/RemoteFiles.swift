import CryptoKit
import AppKit
import UniformTypeIdentifiers

/// File work on SFTP servers that is not a transfer in the queue: new folder, rename, delete,
/// permissions, and opening files through a local cache.
@MainActor
enum RemoteFiles {
    static func changed(_ folder: URL) {
        NotificationCenter.default.post(name: .remoteFolderChanged, object: folder.normalized)
    }

    /// Runs `work` on the server off the main thread, then reloads `folder` and reports errors.
    static func perform(_ title: String, in folder: URL, then: (@MainActor @Sendable () -> Void)? = nil,
                        _ work: @escaping @Sendable (RemoteClient) throws -> Void) {
        Task {
            do {
                try await offMainBlocking { try work(try RemoteSessions.client(for: folder)) }
                changed(folder)
                then?()
            } catch {
                changed(folder)
                Alerts.error(title, error)
            }
        }
    }

    // MARK: Changes

    static func newFolder(in tab: TabModel) {
        let folder = tab.url
        // At the top of an S3 server a new folder is a bucket, which cannot be renamed: its name first (#69).
        if folder.isS3 && (folder.path.isEmpty || folder.path == "/") { newBucket(in: tab); return }
        make(in: tab, failed: String(localized: "Could not create a folder")) { client in
            let path = try uniquePath(client, folder.path.isEmpty ? "/" : folder.path, String(localized: "New Folder"))
            try client.makeDirectory(path)
            return path
        }
    }

    /// Asks for the name until it is one that S3 takes, then makes the bucket.
    private static func newBucket(in tab: TabModel) {
        let title = String(localized: "Could not create the bucket")
        var name = ""
        while true {
            guard let typed = Alerts.ask(String(localized: "Name of the new bucket (it cannot be changed later)"), value: name,
                                         button: String(localized: "Create", comment: "Button: make the bucket")) else { return }
            name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
            if S3BucketName.isValid(name) { break }
            Alerts.error(title, detail: String(localized: "A bucket name has 3 to 63 characters: lowercase letters a–z, digits, hyphens and dots. It begins and ends with a letter or a digit."))
        }
        let bucket = name
        make(in: tab, rename: false, failed: title) { client in
            guard try !client.isPresent("/" + bucket) else {
                throw RemoteError.status(4, String(localized: "“\(bucket)” already exists.", comment: "%@ is a file name"))
            }
            try client.makeDirectory("/" + bucket)
            return "/" + bucket
        }
    }

    /// Makes something in the folder of `tab`, off the main thread, then selects it (`work` returns its
    /// path) and starts its rename.
    private static func make(in tab: TabModel, rename: Bool = true, failed title: String,
                             _ work: @escaping @Sendable (RemoteClient) throws -> String) {
        let folder = tab.url
        Task {
            do {
                let path = try await offMainBlocking { try work(try RemoteSessions.client(for: folder)) }
                let url = folder.appendingPathComponent((path as NSString).lastPathComponent).normalized
                changed(folder)
                tab.selection = [url]
                if rename { tab.renameRequest = url }
            } catch {
                Alerts.error(title, error)
            }
        }
    }

    static func newTextFile(in tab: TabModel) {
        let folder = tab.url
        make(in: tab, failed: String(localized: "Could not create a file")) { client in
            let path = try uniquePath(client, folder.path, String(localized: "New Text File", comment: "Name of a new empty text file, without the .txt extension") + ".txt")
            try client.createEmptyFile(path)
            return path
        }
    }

    /// Renames on the server and returns the new address at once; the folder reloads when done.
    static func rename(_ url: URL, to name: String) -> URL? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean != url.lastPathComponent else { return nil }
        guard !clean.contains("/") else { Alerts.error(String(localized: "A name cannot contain “/”")); return nil }
        let folder = url.deletingLastPathComponent().normalized
        let target = folder.appendingPathComponent(clean).normalized
        perform(String(localized: "Could not rename “\(url.lastPathComponent)”", comment: "%@ is a file name"), in: folder) { client in
            if try client.isPresent(target.path) { throw RemoteError.status(4, String(localized: "“\(clean)” already exists.", comment: "%@ is a file name")) }
            try client.rename(url.path, to: target.path)
        }
        return target
    }

    /// A server has no Trash: ask, then delete for good.
    static func delete(_ urls: [URL]) {
        guard let first = urls.first else { return }
        let alert = NSAlert()
        let name = first.lastPathComponent
        alert.messageText = urls.count == 1
            ? String(localized: "Delete “\(name)” permanently?", comment: "%@ is a file name")
            : String(localized: "Delete \(urls.count) items permanently?")
        alert.informativeText = (first.isMTP ? first.host.map(MTPPhones.name) : ServerStore.shared.displayName(for: first)).map {
            String(localized: "\($0) has no Trash. Deleted items cannot be restored.", comment: "%@ is a server name")
        } ?? String(localized: "The server has no Trash. Deleted items cannot be restored.")
        alert.addButton(withTitle: String(localized: "Delete"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        // Return must not delete what cannot be taken back; Escape cancels; one question at a time.
        guard DestructiveAsk.confirm(alert) else { return }
        let folder = first.deletingLastPathComponent().normalized
        let title = urls.count == 1
            ? String(localized: "Could not delete “\(name)”", comment: "%@ is a file name")
            : String(localized: "Could not delete \(urls.count) items")
        Task {
            let error = await FileQueue.deleteOnServer(urls, in: folder)
            // Also after an error or Cancel: a part of it may be gone.
            changed(folder)
            if let error { Alerts.error(title, error) }
        }
    }

    static func changePermissions(_ items: [FileItem]) {
        guard let first = items.first else { return }
        // The editor's own reading of "drwxrwSr-x": the letters s, S, t and T are setuid, setgid
        // and sticky, not execute bits, and they must be offered back as they are.
        let current = first.permissions.count == 10 ? String(format: "%03o", PermissionsEditor.bits(first.permissions)) : "644"
        let question = items.count == 1
            ? String(localized: "Permissions for “\(first.name)” (octal, e.g. 644 or 755)", comment: "%@ is a file name")
            : String(localized: "Permissions for \(items.count) items (octal, e.g. 644 or 755)")
        guard let text = Alerts.ask(question, value: current, button: String(localized: "Change", comment: "Button: change the permissions")),
              let mode = UInt32(text, radix: 8), mode <= 0o7777 else { return }
        let folder = first.url.deletingLastPathComponent().normalized
        perform(String(localized: "Could not change the permissions"), in: folder) { client in
            for item in items { try client.setPermissions(item.url.path, mode) }
        }
    }

    nonisolated static func uniquePath(_ client: RemoteClient, _ folder: String, _ name: String) throws -> String {
        let base = folder.hasSuffix("/") ? folder : folder + "/"
        if try !client.isPresent(base + name) { return base + name }
        let isFolder = (try? client.stat(base + name))?.isDirectory == true
        let separator = name.contains(" ") ? " " : "-"
        for n in 2... {
            let candidate = base + NumberedName.with(name, isFolder: isFolder, insert: separator + "\(n)")
            if try !client.isPresent(candidate) { return candidate }
        }
        return base + name
    }

    // MARK: Opening through the cache

    nonisolated static var cacheRoot: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent(AppIdentity.id)
    }

    /// Where a server file is kept while it is open:
    /// ~/Library/Caches/<bundle id>/<scheme>/<server>/<hash of the address>/<name>.
    ///
    /// One folder per server file, named after a hash of its full address. The server's path is
    /// not rebuilt locally: a name like "../../.zshrc" must not land outside the cache, and
    /// Report.txt and report.txt (two files on Linux, one on a Mac disk) must not share a copy,
    /// or saving one would upload it over the other.
    static func cacheURL(for url: URL) -> URL {
        let root = cacheRoot
        let server = (RemoteTarget(url)?.display ?? "server").replacingOccurrences(of: "/", with: "_")
        let scheme = (url.scheme ?? "sftp").filter(\.isLetter)
        let digest = SHA256.hash(data: Data(url.normalized.absoluteString.utf8))
        let hash = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
        let name = RemoteName.isSafe(url.lastPathComponent) ? url.lastPathComponent : "file"
        let local = root.appendingPathComponent(scheme).appendingPathComponent(RemoteName.isSafe(server) ? server : "server")
            .appendingPathComponent(hash).appendingPathComponent(name)
        return local.isInside(root) ? local : root.appendingPathComponent("invalid/\(hash)/file")
    }

    /// A cached copy is still good when its size and date match the server's.
    private static func isFresh(_ item: FileItem) -> Bool {
        let local = cacheURL(for: item.url)
        // Up to 0.9.3 copies from an FTP server that tells no permissions could not be read by anyone (#64).
        guard FileManager.default.isReadableFile(atPath: local.path),
              let v = try? local.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return false }
        let sameSize = item.size == nil || Int64(v.fileSize ?? -1) == item.size
        let sameDate = item.modified == nil || abs((v.contentModificationDate ?? .distantPast).timeIntervalSince(item.modified!)) < 2
        return sameSize && sameDate
    }

    /// Removes the copies used longest ago when all of them together are too large (#13).
    static func trimCache() {
        let root = cacheRoot, keep = RemoteEdits.shared.copiesInUse
        Task.detached(priority: .utility) { ServerFileCache.trim(root, keep: keep) }
    }

    /// Makes local copies of the items (downloading what is missing or old) and hands them over.
    static func withLocalCopies(_ items: [FileItem], _ use: @escaping @MainActor ([URL]) -> Void) {
        let files = items.filter { !$0.isDirectory }
        guard !files.isEmpty else { return }
        // A copy with edits that never reached the server is kept as it is: downloading over
        // it would throw the edits away. RemoteEdits sends it again when it is opened.
        for file in files { _ = RemoteEdits.shared.bringBack(cacheURL(for: file.url)) }
        let stale = files.filter { !isFresh($0) && !RemoteEdits.shared.hasUnsentEdits(cacheURL(for: $0.url)) }
        let locals = files.map { cacheURL(for: $0.url) }
        locals.forEach(ServerFileCache.touch)
        if stale.isEmpty { use(locals); return }
        // One job per file: each file has a cache folder of its own. It is fetched beside the old copy and
        // takes its place when it is complete: a download that broke off must never lie where edits are
        // looked for, or it would be sent to the server as one.
        var left = stale.count
        var allOK = true
        for item in stale {
            let local = cacheURL(for: item.url)
            let folder = local.deletingLastPathComponent().appendingPathComponent("new-" + UUID().uuidString.prefix(8))
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            FileQueue.shared.fetch(item.url, to: folder) { ok in
                let fresh = folder.appendingPathComponent(item.url.lastPathComponent)
                // Keep the server's date on the copy, so the next open can see it is still fresh.
                if let date = item.modified {
                    try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: fresh.path)
                }
                allOK = RemoteEdits.shared.replaceCopy(local, with: ok ? fresh : nil, serverModified: item.modified) && allOK
                try? FileManager.default.removeItem(at: folder)
                left -= 1
                if left == 0 && allOK { use(locals) }
                if left == 0 { trimCache() }
            }
        }
    }

    static func open(_ items: [FileItem]) {
        let items = items.filter { $0.isDirectory || RemoteEdits.shared.settleBeforeOpening(cacheURL(for: $0.url)) }
        withLocalCopies(items) { urls in
            for (item, url) in zip(items.filter { !$0.isDirectory }, urls) {
                RemoteEdits.shared.watch(url, remote: item.url, serverModified: item.modified)
                NSWorkspace.shared.open(url)
            }
        }
    }

    static func quickLook(_ items: [FileItem]) {
        withLocalCopies(items) { urls in QuickLook.shared.toggle(urls) }
    }

    static func downloadToDownloads(_ items: [FileItem]) {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        FileQueue.shared.copy(items.map(\.url), to: downloads)
    }
}

/// Dragging a server file out of Bamboo: Finder gets a file promise (it is downloaded where it is
/// dropped), Bamboo itself reads the server address from its own pasteboard type.
final class RemoteDragItem: NSFilePromiseProvider {
    static let addressType = NSPasteboard.PasteboardType(AppIdentity.sub("sftp-url"))

    convenience init(_ item: FileItem) {
        let type = item.isDirectory ? UTType.folder : (UTType(filenameExtension: item.url.pathExtension) ?? .data)
        self.init(fileType: type.identifier, delegate: RemoteDragDelegate.shared)
        userInfo = item.url
    }

    override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        [Self.addressType] + super.writableTypes(for: pasteboard)
    }

    override func writingOptions(forType type: NSPasteboard.PasteboardType, pasteboard: NSPasteboard) -> NSPasteboard.WritingOptions {
        type == Self.addressType ? [] : super.writingOptions(forType: type, pasteboard: pasteboard)
    }

    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        if type == Self.addressType { return (userInfo as? URL)?.absoluteString }
        return super.pasteboardPropertyList(forType: type)
    }
}

/// Holds no state, so one instance serves every drag.
final class RemoteDragDelegate: NSObject, NSFilePromiseProviderDelegate, @unchecked Sendable {
    static let shared = RemoteDragDelegate()

    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        (provider.userInfo as? URL)?.lastPathComponent ?? String(localized: "Download", comment: "Fallback file name for a dragged server file")
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL,
                             completionHandler: @escaping (Error?) -> Void) {
        guard let remote = provider.userInfo as? URL else { completionHandler(nil); return }
        let folder = url.deletingLastPathComponent()
        // AppKit's handler may be called from any thread.
        nonisolated(unsafe) let completionHandler = completionHandler
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                // Tell the app that received the drop whether the file really arrived.
                FileQueue.shared.copy([remote], to: folder) { ok in
                    completionHandler(ok ? nil : CocoaError(.fileWriteUnknown, userInfo: [NSURLErrorKey: url]))
                }
            }
        }
    }
}
