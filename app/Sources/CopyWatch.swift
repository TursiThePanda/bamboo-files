import Foundation

/// What every copy with copyfile on this Mac's disks and shares has in common, called from its status callback:
/// which errors end the copy, and folders that are locked or read-only.
final class CopyWatch {
    /// The first error that ended the copy, with the file it was on.
    private(set) var failure: (code: Int32, path: String?)?
    /// Copied folders whose lock was taken off, or that were made writable, while their contents arrive, with what they had.
    private var unlocked: [String: (flags: UInt32, mode: mode_t)] = [:]

    /// A locked folder: copyfile locks the new folder as soon as it has made it, and then
    /// nothing can be put into it. The lock comes off until the folder is full. (copyfile
    /// sets it again on the way out of the folder; the line below is for when it does not.)
    /// The same for a folder that is read-only.
    func folder(what: Int32, stage: Int32, target: UnsafePointer<CChar>?) {
        guard stage == COPYFILE_FINISH, let target else { return }
        if what == COPYFILE_RECURSE_DIR {
            var info = stat()
            let locks = UInt32(UF_IMMUTABLE | UF_APPEND)
            if lstat(target, &info) == 0, info.st_flags & locks != 0 || info.st_mode & S_IRWXU != S_IRWXU {
                if info.st_flags & locks != 0 { chflags(target, info.st_flags & ~locks) }
                if info.st_mode & S_IRWXU != S_IRWXU { chmod(target, info.st_mode & 0o7777 | S_IRWXU) }
                unlocked[String(cString: target)] = (info.st_flags, info.st_mode & 0o7777)
            }
        } else if what == COPYFILE_RECURSE_DIR_CLEANUP, let had = unlocked.removeValue(forKey: String(cString: target)) {
            chmod(target, had.mode)
            chflags(target, had.flags)
        }
    }

    /// The answer to an error (stage COPYFILE_ERR).
    func failed(what: Int32, code: Int32, source: UnsafePointer<CChar>?) -> Int32 {
        // An attribute the target disk cannot hold is dropped, as Finder does: the contents
        // still arrive. (If copyfile counts it as a failure of the file, that comes as an
        // error of its own.) One of them is macOS's own com.apple.provenance, which is on most files: an SMB
        // share can refuse it for a name that begins with a dot, as the name of an unfinished copy does.
        if what == COPYFILE_COPY_XATTR { return COPYFILE_CONTINUE }
        // Anything else ends this copy. "Continue" here made copyfile carry on and report
        // success, so a move then deleted source files that had never arrived, and on a full
        // disk it tried the same file again for ever.
        if failure == nil { failure = (code == 0 ? EIO : code, source.map { String(cString: $0) }) }
        return COPYFILE_QUIT
    }

    /// After copyfile returned `rc` with `code` in errno: throws when anything could not be copied.
    func check(_ rc: Int32, _ code: Int32, from: URL) throws {
        if let failure {
            // Name the file inside a folder that failed, not only the folder.
            var text = NSError(domain: NSPOSIXErrorDomain, code: Int(failure.code)).localizedDescription
            if let path = failure.path, path != from.path {
                let inside = path.hasPrefix(from.path + "/") ? String(path.dropFirst(from.path.count + 1)) : (path as NSString).lastPathComponent
                text = "\(inside): \(text)"
            }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(failure.code), userInfo: [NSLocalizedDescriptionKey: text])
        }
        if rc != 0 { throw NSError(domain: NSPOSIXErrorDomain, code: Int(code == 0 ? EIO : code)) }
    }

    /// From a phone there are only the data and dates to read.
    static func flags(fromPhone: Bool) -> copyfile_flags_t {
        // COPYFILE_CLONE brings "never follow a link" and "never write over a file" with it; the
        // phone copies ask for both by name. Without them a link inside a folder arrived as a
        // copy of whatever it points to, a large folder included.
        copyfile_flags_t(fromPhone ? COPYFILE_DATA | COPYFILE_STAT | COPYFILE_RECURSIVE | COPYFILE_NOFOLLOW_SRC | COPYFILE_EXCL
                                   : COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_CLONE)
    }

    /// A copy without progress. `target` must not exist yet; what a failed copy left there is the caller's to remove.
    static func copy(_ source: URL, to target: URL, fromPhone: Bool = false) throws {
        let watch = CopyWatch(), state = copyfile_state_alloc()
        defer { copyfile_state_free(state) }
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), Unmanaged.passUnretained(watch).toOpaque())
        let callback: copyfile_callback_t = { what, stage, _, source, target, ctx in
            let code = errno   // read first: after anything else it may belong to another call
            guard let ctx else { return stage == COPYFILE_ERR ? COPYFILE_QUIT : COPYFILE_CONTINUE }
            let watch = Unmanaged<CopyWatch>.fromOpaque(ctx).takeUnretainedValue()
            watch.folder(what: what, stage: stage, target: target)
            return stage == COPYFILE_ERR ? watch.failed(what: what, code: code, source: source) : COPYFILE_CONTINUE
        }
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(callback, to: UnsafeRawPointer.self))
        let rc = copyfile(source.path, target.path, state, flags(fromPhone: fromPhone)), code = errno
        try withExtendedLifetime(watch) { try watch.check(rc, code, from: source) }
    }
}
