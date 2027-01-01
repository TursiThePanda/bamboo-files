import AppKit
import Combine
import os

extension JobWorker {
    /// Upload, download, or server to server (a rename on the same server, else through a
    /// temporary local copy). Same conflict dialog, progress, pause and cancel as local copies.
    func runRemote() -> Result {
        let fm = FileManager.default
        /// Asked for each time: a server closes a connection that waits through a long transfer, and
        /// the pool then opens a new one (#63).
        func client(_ url: URL) throws -> RemoteClient {
            guard RemoteTarget(url) != nil else { throw RemoteError.connection(String(localized: "Not a server address")) }
            return try RemoteSessions.client(for: url)
        }
        /// Whether something has this name. Throws when that cannot be found out: it must never be
        /// taken for a free name, since the transfer would write over what is there.
        func present(_ url: URL) throws -> Bool {
            if url.isFileURL { return FolderMerge.localExists(url) }
            // Once more on a new connection: the first call may be the one that finds the old one dead.
            do { return try client(url).isPresent(url.path) } catch { return try client(url).isPresent(url.path) }
        }
        /// What the conflict dialog shows of an item: from the disk, or what the server says.
        func side(_ url: URL, deep: Bool = true) -> ConflictSide {
            if url.isFileURL { return .local(url, deep: deep, isCancelled: { [job] in job.cancelRequested }) }
            guard let attrs = try? client(url).stat(url.path) else { return ConflictSide(url: url) }
            return ConflictSide(url: url, isDirectory: attrs.isDirectory, size: attrs.isDirectory ? nil : attrs.byteCount,
                                modified: attrs.modified)
        }
        func sameServer(_ a: URL, _ b: URL) -> Bool {
            !a.isFileURL && !b.isFileURL && RemoteTarget(a)?.key == RemoteTarget(b)?.key
        }

        /// Whether an item of the source is counted in the total (a rename on one server moves no bytes).
        func counted(_ src: URL) -> Bool { !(kind == .move && sameServer(src, destination)) }
        func sizeOf(_ url: URL, isCancelled: @escaping () -> Bool = { false }) -> Int64 {
            url.isFileURL ? Self.size(of: url, isCancelled: isCancelled) : ((try? remoteSize(try client(url), url.path, isCancelled: isCancelled)) ?? 0)
        }
        /// What stays behind (skipped, failed) will not be transferred: the bar must still reach its end.
        func leftBehind(_ src: URL) {
            guard counted(src) else { return }
            let size = sizeOf(src, isCancelled: { [job] in job.cancelRequested })
            publish { $0.totalBytes = max(0, $0.totalBytes - size) }
        }
        let localStore = LocalMergeStore()
        let serverStore = ServerMergeStore({ try client($0) }, present: present)
        func store(_ url: URL) -> MergeStore { url.isFileURL ? localStore : serverStore }

        // Count the bytes first, for the progress bar.
        // A folder on a server is looked through before anything is fetched: one that cannot be copied
        // (a link back into itself, no access) is left out with its reason, instead of being fetched
        // half. Nothing of it is counted.
        var total: Int64 = 0
        var refused: [String: String] = [:]
        for src in sources where counted(src) {
            if src.isFileURL { total = total.addingCapped(sizeOf(src)); continue }
            do { total = total.addingCapped(try remoteSize(try client(src), src.path, isCancelled: { [job] in job.cancelRequested })) }
            catch is RemoteTree.Cancelled { return .cancelled }
            catch { refused[src.absoluteString] = error.localizedDescription }
        }
        publish { [total] in $0.totalBytes = total }
        startTime = Date()
        var errors: [String] = []

        struct Cancelled: Error {}
        /// Something of the person's lies under another name than expected: said even when the job was cancelled.
        var mustTell = false
        func stopped() -> Result { mustTell ? .failed(errors.joined(separator: "\n")) : .cancelled }

        /// What a failed copy left under its final name, as a sentence for the message; nil when nothing is there.
        func incomplete(_ target: URL) -> String? {
            // A file that was only to be opened: its unfinished copy is removed right away.
            if target.isFileURL, target.isInside(RemoteFiles.cacheRoot) { return nil }
            guard (try? present(target)) == true else { return nil }
            let place = target.isFileURL ? target.path : target.absoluteString
            return String(localized: "The copy is incomplete. What arrived is left in \(place)", comment: "%@ is the path of the unfinished copy")
        }

        /// A move on one server: a rename, no copy. Whatever goes wrong, nothing is removed here: the
        /// item under the new name may be the only one there is.
        func moveOnServer(_ src: URL, to target: URL, replacing: Bool, slow: Bool) throws {
            let landing = replacing ? Self.temporaryName(beside: target) : target
            func back() -> Bool { (try? client(landing).rename(landing.path, to: src.path)) != nil }
            do {
                let server = try client(src)
                if let s3 = server as? S3Client {
                    try s3.rename(src.path, to: landing.path, cancelled: { [job] in job.cancelRequested })
                } else {
                    try server.rename(src.path, to: landing.path)
                }
            } catch {
                switch (try? present(landing), try? present(src)) {
                case (false?, _):
                    if error is CancellationError { throw Cancelled() }
                    throw error
                case (true?, false?): break   // done, only the answer was lost
                case (let there, _):
                    // S3 copies object by object and then deletes, and something of it did not work. Under a temporary name
                    // there is nothing but what this move put there, so it can go back.
                    if replacing, there == true, back() { throw error }
                    throw SafeReplace.Divided(from: src.path, to: landing.path, underlying: error, whole: !replacing && error is S3Client.OriginalsLeft)
                }
            }
            guard replacing else { return }
            do { leftover(try swapIn(landing.path, for: target, on: { try client(target) }, slow: slow)) } catch {
                let stranded = error as? SafeReplace.Stranded
                if back() {
                    if let stranded { throw SafeReplace.Stranded(path: src.path, old: stranded.old, underlying: stranded.underlying) }
                    throw error
                }
                throw stranded ?? SafeReplace.Stranded(path: landing.path, old: nil, underlying: error)
            }
        }
        /// The replace worked, but the old item could not be removed under its hidden name.
        func leftover(_ path: String?) {
            guard let path else { return }
            let text = String(localized: "The replaced item could not be removed completely. What is left of it: \(path)", comment: "%@ is a path on a server")
            // An edit has arrived whole: as a failure it would count as not sent (#80).
            if job.overwrite { job.notices.append(text) } else { errors.append(text) }
        }

        /// Puts one item at `target` (the old item there, if `replacing`, goes when the new one is
        /// complete). Never takes the source away, except that a rename on one server moves it.
        /// Takes away what a failed or cancelled replace wrote under the temporary name; an item that
        /// was there before is never removed for a cancel or an error (#1, #2). Throws `Cancelled`
        /// when the job was cancelled.
        func put(_ src: URL, at wanted: URL, replacing: Bool) throws -> RemoteMerge.Sent {
            do { return try send(src, at: wanted, replacing: replacing) } catch {
                if error is SafeReplace.Stranded || error is SafeReplace.HalfWritten || error is SafeReplace.Divided { mustTell = true }
                throw error
            }
        }
        func send(_ src: URL, at wanted: URL, replacing: Bool) throws -> RemoteMerge.Sent {
            var target = wanted
            cutOff = nil
            // An edited file goes back into its place: it keeps its permissions and its owner, and a
            // link to it stays a link.
            var edited: RemoteAttributes?
            var isLink = false
            if replacing, job.overwrite, !target.isFileURL {
                let server = try client(target)
                if try server.lstat(target.path).isSymlink {
                    let real = try server.realPath(target.path)
                    if real != target.path, let place = RemoteTarget(target) { target = place.url(path: real).normalized } else { isLink = true }
                }
                edited = try server.stat(target.path)
            }
            /// S3 and phones: a rename there is a copy, so the old item is removed, not set aside.
            let slowSwap = replacing && !(target.isFileURL || target.isSFTP || target.isFTP)
            if kind == .move && sameServer(src, target) {
                do {
                    try moveOnServer(src, to: target, replacing: replacing, slow: slowSwap)
                    return .moved
                } catch is MTPCannotMove {
                    // This phone does not move items: through this Mac then, like between two servers.
                    // The source goes only when everything has arrived (#86).
                    let size = sizeOf(src, isCancelled: { [job] in job.cancelRequested })
                    publish { $0.totalBytes = $0.totalBytes.addingCapped(size) }
                }
            }
            /// S3 puts a new object in place of the old one only when all of it has arrived, so a file
            /// needs no temporary name there.
            var atomic = false
            if replacing, target.isS3 {
                var isDir: ObjCBool = false
                let isFile = try src.isFileURL ? fm.fileExists(atPath: src.path, isDirectory: &isDir) && !isDir.boolValue : !client(src).stat(src.path).isDirectory
                atomic = try isFile && !client(target).stat(target.path).isDirectory
            }
            // What comes to this Mac gets its name when it is complete (#59), except on a phone, where a
            // rename may be a copy.
            let isPart = target.isFileURL && (replacing || !Phones.contains(target))
            func notRemoved(_ url: URL) {
                job.notices.append(String(localized: "The unfinished copy could not be removed: \(url.absoluteString)", comment: "%@ is a path"))
            }
            // So does what goes to an SFTP or FTP server (#117). S3 shows an object only when it is whole, and
            // the phone helper has temporary names of its own.
            var isUpload = target.isSFTP || target.isFTP
            if isUpload, !replacing {
                var isDir: ObjCBool = false
                let isFolder = try src.isFileURL ? fm.fileExists(atPath: src.path, isDirectory: &isDir) && isDir.boolValue : client(src).stat(src.path).isDirectory
                isUpload = try uploads.canRename(beside: target, isFolder: isFolder)
                if let left = uploads.takeTryLeft() { notRemoved(left) }
            }
            let landing = isPart ? parts.name(beside: target) : isUpload ? uploads.name(beside: target)
                : replacing && !atomic ? Self.temporaryName(beside: target) : target
            func removeLanding() {
                if atomic { return }
                if landing.isFileURL { removePart(landing); return }
                // A server that does not answer is the usual reason for a cancel, so this is said then, too.
                if !uploads.remove(landing) { notRemoved(landing) }
            }
            /// An upload of a folder that broke off: the file that is half there goes, the folder gets its name.
            func keepFolder() -> Bool {
                guard (try? client(landing).stat(landing.path).isDirectory) == true else { return false }
                if let cutOff, (try? client(landing).removeRecursively(cutOff)) == nil, (try? client(landing).isPresent(cutOff)) != false { return false }
                return (try? uploads.rename(landing, to: target)) != nil
            }
            /// Writes an edited file into the one on the server. Not stopped by Cancel: half of the new
            /// content in the file is what must not happen.
            func writeInto(_ old: RemoteAttributes, using temporary: String?) throws {
                let server = try client(target)
                try SafeReplace.writeInto(using: temporary, unchanged: {
                    guard let now = try? client(target).stat(target.path), let date = now.modified else { return false }
                    return now.size == old.size && date == old.modified
                }, on: server) {
                    try server.upload(src, to: target.path, mode: (old.permissions ?? 0) & 0o7777) { _ in true }
                }
            }
            // Two addresses of one item: see `SameItem`. An object store has no landing name to look for, so
            // there the source must be as it was once the new object is in place.
            let guarded = kind == .move && replacing
            let original = guarded && src.isFileURL ? FileIdentity(src) : nil
            let object = try guarded && atomic && !src.isFileURL ? client(src).stat(src.path) : nil
            func refuseSame() throws {
                guard guarded, !atomic else { return }
                let beside = src.deletingLastPathComponent().appendingPathComponent(landing.lastPathComponent, isDirectory: false)
                if try src.isFileURL ? Self.isSameFolder(src, landing) : client(src).isPresent(beside.path) { throw SameItem() }
            }
            do {
                var items = SourceItems()
                switch (src.isFileURL, landing.isFileURL) {
                case (true, false):
                    // FTP servers that do not tell the mode of the old file (no bits at all) keep their own
                    // for the new one, too: the mode of the copy on this Mac says nothing about it (#64).
                    let setMode = edited.map { ($0.permissions ?? 0) & 0o7777 != 0 } ?? true
                    do { try upload(src, client(landing), landing.path, setMode: setMode, &items) } catch {
                        // The folder takes no new files, but the file itself may well be the person's to
                        // change (one's own config file in a system folder): then straight into it. The
                        // whole new version is on this Mac.
                        guard let edited, !edited.isDirectory, !atomic, !job.cancelRequested, Self.isRefusal(error),
                              (try? present(landing)) == false else { throw error }
                        uploads.settled(landing)
                        try writeInto(edited, using: nil)
                        return .copied {}
                    }
                case (false, true):
                    items = try download(client(src), src.path, landing)
                case (false, false):
                    // Server to server: through a temporary local copy.
                    let tmp = fm.temporaryDirectory.appendingPathComponent("bamboo-\(UUID().uuidString)")
                    try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
                    defer { try? fm.removeItem(at: tmp) }
                    let local = tmp.appendingPathComponent(src.lastPathComponent)
                    items = try download(client(src), src.path, local, counting: false)
                    // Straight over the old object: only with the whole new one in hand.
                    if atomic, !items.reasons.isEmpty {
                        throw RemoteError.status(4, String(localized: "Some items could not be copied: \(SourceItems.names(items.left, items.reasons))", comment: "%@ is a list of file names"))
                    }
                    if !job.cancelRequested {
                        var second = SourceItems()
                        try upload(local, client(landing), landing.path, &second)
                        // Nothing may be missing between the two halves.
                        for path in second.left + second.links { items.leave(path, because: second.reasons[path]) }
                    }
                default:
                    try copy(src, to: landing)
                    items.arrived(file: src.path)
                }
                if job.cancelRequested { throw Cancelled() }
                // The old item goes only for a whole new one: not for one that lacks what the server refused.
                if replacing, !items.reasons.isEmpty {
                    throw RemoteError.status(4, String(localized: "Some items could not be copied: \(SourceItems.names(items.left, items.reasons))", comment: "%@ is a list of file names"))
                }
                try refuseSame()
                if replacing && !atomic {
                    if target.isFileURL {
                        try swapIn(landing, for: target)
                    } else if let edited, try mustStay(edited, landing.path, on: client(landing)) || isLink {
                        try writeInto(edited, using: landing.path)
                        if (try? client(landing).isPresent(landing.path)) == false { uploads.settled(landing) }
                    } else {
                        leftover(try swapIn(landing.path, for: target, on: { try client(target) }, slow: slowSwap))
                        uploads.settled(landing)
                    }
                }
                if isPart, !replacing { try UnfinishedCopies.rename(landing, to: target) }
                if isUpload, !replacing { try uploads.rename(landing, to: target) }
                if kind == .copy, !items.left.isEmpty {
                    errors.append("\(src.lastPathComponent): " + String(localized: "Some items could not be copied: \(SourceItems.names(items.left, items.reasons))", comment: "%@ is a list of file names"))
                }
                return .copied { [items] in
                    if guarded, src.isFileURL, FileIdentity(src) != original { throw SameItem() }
                    if let object {
                        let now = try client(src).stat(src.path)
                        if now.modified != object.modified || now.size != object.size { throw SameItem() }
                    }
                    try items.takeAway(from: src.isFileURL ? LocalSource() : ServerSource(client: try client(src)))
                }
            } catch {
                // A cancelled copy leaves nothing behind. One that failed under its final name is
                // reported as incomplete by the caller. A replace that already took the old item away,
                // or was writing into it, keeps the new one: it is the only whole copy there.
                let cancelled = error is Cancelled || job.cancelRequested
                if error is SafeReplace.Stranded || error is SafeReplace.HalfWritten {
                    if isPart { removeUnlessKept(landing, error) }
                    uploads.settled(landing)
                    throw error
                }
                if cancelled || replacing { removeLanding() } else if isPart {
                    // Half a file is of no use. A folder is: it gets its name, and the message says that it is incomplete.
                    var isDir: ObjCBool = false
                    let isFolder = fm.fileExists(atPath: landing.path, isDirectory: &isDir) && isDir.boolValue
                    if error is UnfinishedCopies.NameTaken || !isFolder || (try? UnfinishedCopies.rename(landing, to: target)) == nil { removeLanding() }
                } else if isUpload, error is UnfinishedCopies.NameTaken || !keepFolder() {
                    removeLanding()
                }
                if cancelled { throw Cancelled() }
                throw error
            }
        }

        /// The folder merge: both folders are walked, only what is missing or chosen is transferred.
        /// Returns true when the job was cancelled.
        func mergeFolder(_ src: URL, into target: URL) -> Bool {
            let hooks = RemoteMerge.hooks(
                move: kind == .move,
                store: store,
                transfer: RemoteMerge.Move(
                    copy: { s, d in
                        if !d.isFileURL || Phones.contains(d) { try Self.refuseLink(s) }
                        do { return try put(s, at: d, replacing: false) } catch {
                            if error is Cancelled || error is SafeReplace.Divided || error is UnfinishedCopies.NameTaken { throw error }
                            guard let text = incomplete(d) else { throw error }
                            throw Unfinished(errorDescription: error.localizedDescription + "\n" + text)
                        }
                    },
                    replace: { [self] s, d in
                        if !d.isFileURL || Phones.contains(d) { try Self.refuseLink(s) }
                        // The item to be replaced must not hold the one that replaces it.
                        if holds(d, s) {
                            throw RemoteError.unexpected(String(localized: "“\(d.lastPathComponent)” cannot be replaced by an item it contains.", comment: "%@ is a file or folder name"))
                        }
                        return try put(s, at: d, replacing: true)
                    }),
                isCancelled: { [job] in job.cancelRequested },
                decide: { [self] s, d in
                    // Folder against file (either way) is asked like any conflict; Merge is not offered.
                    switch resolveConflict(d, incoming: { side(s, deep: $0) }, existing: { side(d, deep: $0) }, noTrash: !hasTrash(d), inMerge: true) {
                    case .replace, .merge: return .replace
                    case .keepBoth: return .keepBoth
                    case .skip: return .skip
                    case .cancel: return .cancel
                    }
                },
                unique: { [self] in try uniqueTarget($0, client: $0.isFileURL ? nil : client($0)) },
                left: leftBehind)
            let result = FolderMerge.merge(src, into: target, move: kind == .move, hooks: hooks)
            errors += result.errors
            return result.cancelled
        }

        /// Nothing was sent: it is not known whether the name is taken.
        func unchecked(_ src: URL, _ error: Error) {
            errors.append("\(src.lastPathComponent): " + String(localized: "Nothing was copied, because Bamboo could not check whether an item of this name is already there. \(error.localizedDescription)", comment: "%@ is the reason, a sentence of its own"))
            leftBehind(src)
        }

        for src in sources {
            if job.cancelRequested { return stopped() }
            if !src.isFileURL, !RemoteName.isSafe(src.lastPathComponent) {
                errors.append(String(localized: "“\(src.lastPathComponent)”: not a name Bamboo will copy", comment: "%@ is a file name on a server"))
                leftBehind(src)
                continue
            }
            if let reason = refused[src.absoluteString] {
                errors.append("\(src.lastPathComponent): \(reason)")
                continue
            }
            var target = destination.appendingPathComponent(src.lastPathComponent).normalized
            var replacing = false
            var merging = false
            let taken: Bool
            do { taken = try present(target) } catch {
                unchecked(src, error)
                continue
            }
            if target == src.normalized || FileIdentity.same(target, src) {
                if kind == .move { continue }
                do { target = try uniqueTarget(target, client: target.isFileURL ? nil : client(target)) } catch {
                    unchecked(src, error)
                    continue
                }
            } else if taken, job.overwrite {
                replacing = true
            } else if taken {
                let mergeable = store(src).isMergeableFolder(src) && store(target).isMergeableFolder(target)
                let choice = resolveConflict(target, incoming: { side(src, deep: $0) }, existing: { side(target, deep: $0) }, merge: mergeable, noTrash: !hasTrash(target))
                switch choice {
                case .skip:
                    leftBehind(src)
                    continue
                case .cancel: return stopped()
                case .keepBoth:
                    do { target = try uniqueTarget(target, client: target.isFileURL ? nil : client(target)) } catch {
                        unchecked(src, error)
                        continue
                    }
                case .merge, .replace:
                    // Removing a folder to put something from inside it in its place would remove
                    // the source with it; merging a folder with one that holds it would never end.
                    if holds(target, src) || (choice == .merge && holds(src, target)) {
                        errors.append(choice == .merge
                            ? String(localized: "“\(src.lastPathComponent)” cannot be merged with a folder that contains it.", comment: "%@ is a folder name")
                            : String(localized: "“\(src.lastPathComponent)” cannot be replaced by an item it contains.", comment: "%@ is a file or folder name"))
                        leftBehind(src)
                        continue
                    }
                    // The old item goes when the new one is complete (see `put`).
                    if choice == .merge { merging = true } else { replacing = true }
                }
            }
            publish { $0.currentName = src.lastPathComponent }
            if merging {
                if mergeFolder(src, into: target) { return stopped() }
                continue
            }
            var sent = false
            do {
                let how = try put(src, at: target, replacing: replacing)
                sent = true
                if kind == .move, case .copied(let takeAway) = how { try takeAway() }
            } catch is Cancelled {
                return stopped()
            } catch {
                var text = "\(src.lastPathComponent): \(error.localizedDescription)"
                // A copy that stops halfway leaves what arrived under its final name (a replace takes it
                // away again): the message must say so, and where it lies.
                if !replacing, !sent, !(error is SafeReplace.Divided), !(error is UnfinishedCopies.NameTaken), let left = incomplete(target) { text += "\n" + left }
                errors.append(text)
            }
        }
        return errors.isEmpty ? .ok : .failed(errors.joined(separator: "\n"))
    }

    /// Whether `item` lies inside `folder`: by file identity on this Mac, by address on a server.
    private func holds(_ folder: URL, _ item: URL) -> Bool {
        if folder.isFileURL && item.isFileURL {
            guard let id = FileIdentity(folder) else { return false }
            return FileIdentity.chain(item.deletingLastPathComponent()).contains(id)
        }
        return item.normalized.absoluteString.hasPrefix(folder.normalized.absoluteString + "/")
    }

    /// Replace on a server, the last step: the old item steps aside, the new one (complete under
    /// its temporary name) takes its place, then the old one is removed. If the new one cannot
    /// take the name, the old one gets it back. `client` is asked for each step: the connection may
    /// drop between two of them, and the way back then needs a new one. Returns where the old item
    /// is when it could not be removed.
    private func swapIn(_ new: String, for target: URL, on client: () throws -> RemoteClient, slow: Bool) throws -> String? {
        let old = target.path
        if slow {
            let server = try client()
            let wasFile = (try? server.stat(old).isDirectory) == false
            // A single file that is still there after a refused removal is as it was.
            try SafeReplace.swapIn(new, for: old, on: server) { wasFile && (try? client().isPresent(old)) == true }
            return nil
        }
        // Noted only until this returns: after a crash the old item comes back, otherwise the message says where it is.
        let hidden = uploads.aside(for: target)
        defer { uploads.settled(hidden) }
        let aside = hidden.path
        func isThere(_ path: String) -> Bool? {
            if let known = try? client().isPresent(path) { return known }
            return try? client().isPresent(path)
        }
        func rename(_ from: String, _ to: String) throws {
            do { try client().rename(from, to: to) } catch {
                // Perhaps only the answer was lost.
                if isThere(from) == false, isThere(to) == true { return }
                throw error
            }
        }
        do { try rename(old, aside) } catch {
            // Still under its name: nothing happened. Otherwise the message names both places.
            if isThere(old) == true { throw error }
            throw SafeReplace.Stranded(path: new, old: aside, underlying: error)
        }
        do { try rename(new, old) } catch {
            do { try rename(aside, old) } catch { throw SafeReplace.Stranded(path: new, old: aside, underlying: error) }
            throw error
        }
        do { try client().removeRecursively(aside) } catch {
            if isThere(aside) != false, (try? client().removeRecursively(aside)) == nil { return aside }
        }
        return nil
    }

    /// The server answered that this may not be done here (and not that the connection broke or the disk is full).
    private static func isRefusal(_ error: Error) -> Bool {
        if case RemoteError.status(3, _) = error { return true }
        if case FTPError.reply(let code, _) = error { return code == 550 || code == 553 }
        return false
    }

    /// Gives the new version of an edited file (complete under `path`) the owner and the permissions
    /// of the old one. True when the owner cannot be kept: the new content must then go into the old
    /// file, or a web server's own file would belong to someone else after an edit.
    private func mustStay(_ old: RemoteAttributes, _ path: String, on server: RemoteClient) throws -> Bool {
        guard server.hasPermissions else { return false }
        func sameOwner(_ new: RemoteAttributes) -> Bool { old.uid == nil || old.gid == nil || (new.uid == old.uid && new.gid == old.gid) }
        var same = sameOwner(try server.stat(path))
        if !same, let uid = old.uid, let gid = old.gid {
            try? server.setOwner(path, uid: uid, gid: gid)
            same = sameOwner(try server.stat(path))
        }
        // After the owner: a server takes the set-id bits off when that changes.
        // No bits at all means that the server did not say (FTP).
        if let mode = old.permissions, mode & 0o7777 != 0 { try? server.setPermissions(path, mode & 0o7777) }
        return !same
    }

    private func remoteSize(_ client: RemoteClient, _ path: String, isCancelled: () -> Bool) throws -> Int64 {
        try RemoteTree.size(client, path, isCancelled: isCancelled)
    }

    private func uniqueTarget(_ url: URL, client: RemoteClient?) throws -> URL {
        guard let client else { return FileQueue.uniqueURL(url) }
        let folder = url.deletingLastPathComponent().normalized
        let path = try RemoteFiles.uniquePath(client, folder.path, url.lastPathComponent)
        return folder.appendingPathComponent((path as NSString).lastPathComponent)
    }

    /// Progress inside one file; returns false when the job was cancelled.
    private func fileProgress(_ done: Int64) -> Bool {
        while job.pauseRequested && !job.cancelRequested { Thread.sleep(forTimeInterval: 0.2) }
        currentBytes = done
        report(force: false)
        return !job.cancelRequested
    }

    private func fileDone(_ size: Int64) {
        finishedBytes = finishedBytes.addingCapped(size)
        currentBytes = 0
        report(force: true)
    }

    /// `items` gets what arrived and what was left out.
    private func upload(_ local: URL, _ client: RemoteClient, _ remote: String, inFolder: Bool = false, setMode: Bool = true, _ items: inout SourceItems) throws {
        let fm = FileManager.default
        let attrs = try? fm.attributesOfItem(atPath: local.path)
        let isLink = attrs?[.type] as? FileAttributeType == .typeSymbolicLink
        // Links inside a folder are skipped: following one would upload whatever it points at,
        // even ~/.ssh, from a folder that only looks harmless (one extracted from an archive, say).
        // A link picked on its own is meant, and uploads what it points to.
        if inFolder, isLink { items.skip(link: local.path); return }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: local.path, isDirectory: &isDir) else {
            // Gone since the folder was read, or a link that points nowhere.
            if inFolder { items.leave(local.path); return }
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: local.path])
        }
        let mode = (attrs?[.posixPermissions] as? NSNumber)?.uint32Value ?? (isDir.boolValue ? 0o755 : 0o644)
        if isDir.boolValue {
            if try !client.isPresent(remote) { try client.makeDirectory(remote) }
            if client.hasPermissions { try? client.setPermissions(remote, mode) }
            var inside = SourceItems()
            for child in try fm.contentsOfDirectory(at: local, includingPropertiesForKeys: nil) {
                if job.cancelRequested { return }
                try upload(child, client, remote + "/" + child.lastPathComponent, inFolder: true, &inside)
            }
            if isLink { items.add(inside, through: local.path) } else { items.arrived(folder: local.path); items.add(inside) }
        } else {
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            cutOff = remote
            try client.upload(local, to: remote, mode: setMode || !(client is FTPClient) ? mode & 0o7777 : 0) { fileProgress($0) }
            if !job.cancelRequested {
                cutOff = nil
                fileDone(size)
                items.arrived(file: local.path)
            }
        }
    }

    private func download(_ client: RemoteClient, _ remote: String, _ local: URL, counting: Bool = true) throws -> SourceItems {
        try RemoteTree.download(client, remote, local, RemoteTree.DownloadHooks(
            isCancelled: { [job] in job.cancelRequested },
            progress: counting ? { [self] in fileProgress($0) } : nil,
            fileDone: counting ? { [self] in fileDone($0) } : nil,
            finish: { local, attrs in
                // Downloaded from a server: Gatekeeper asks before it runs, as for Safari's downloads.
                // Folders too, since an app is a folder. (Their contents were marked one by one above.)
                Quarantine.mark(local, recursive: false)
                // Keep the server's date and permissions on the copy, but never set-id bits or write
                // access for others: those are the server's to want, not ours to give.
                var keep: [FileAttributeKey: Any] = [:]
                if let date = attrs.modified { keep[.modificationDate] = date }
                // No bits at all: the server did not say (FTP). The copy keeps the usual ones, or nobody could open it (#64).
                if client.hasPermissions, let mode = attrs.permissions, mode & 0o7777 != 0 { keep[.posixPermissions] = NSNumber(value: mode & 0o0755) }
                try? FileManager.default.setAttributes(keep, ofItemAtPath: local.path)
            }))
    }
}

/// A copy inside a folder merge that stopped halfway: the reason, and where the rest is.
private struct Unfinished: LocalizedError { let errorDescription: String? }

/// A server, a bucket or a phone that a move takes items from.
struct ServerSource: SourceStore {
    let client: RemoteClient
    func removeItem(_ path: String) throws { try client.removeRecursively(path) }
    func removeEmptyDirectory(_ path: String) throws { try client.removeEmptyDirectory(path) }
}

/// A server, a bucket or a phone, for the folder merge.
final class ServerMergeStore: MergeStore {
    private let client: (URL) throws -> RemoteClient
    private let present: (URL) throws -> Bool

    init(_ client: @escaping (URL) throws -> RemoteClient, present: @escaping (URL) throws -> Bool) {
        self.client = client
        self.present = present
    }

    func names(_ folder: URL) throws -> [String] {
        // Names the clients would not hand over anyway are left out; they stay in the source.
        try client(folder).list(folder.path).map(\.name).filter { RemoteName.isSafe($0) }
    }

    func exists(_ url: URL) throws -> Bool { try present(url) }

    func isMergeableFolder(_ url: URL) -> Bool {
        guard !RemoteMerge.isPackageName(url.lastPathComponent), let attrs = try? client(url).lstat(url.path) else { return false }
        // lstat: a link to a folder (the parent, or another tree) is not a folder to merge into.
        return attrs.isRealFolder
    }

    func size(_ url: URL) -> Int64? {
        if let size = (try? client(url) as? FTPClient)?.quickSize(url.path) { return size }
        guard let attrs = try? client(url).stat(url.path), !attrs.isDirectory else { return nil }
        return attrs.byteCount
    }

    func removeIfEmpty(_ folder: URL) { try? client(folder).removeEmptyDirectory(folder.path) }
}
