import Foundation

/// What the image viewer knew about the file it showed (BAM-153), to tell before a trash, a
/// move or a rename that the file at that name is still the one on screen. Another app, Finder
/// or another computer on the same share can delete a file and rename a second one to its name
/// while the viewer shows the first.
///
/// What is compared: the size, the modification time, the creation time and, on a disk of this
/// Mac only, the disk and the file's number. The number is left out on a share because a share
/// may make its numbers up and change them between two mounts, so it would call the same file
/// another one; and it is never the only proof.
///
/// When this can be wrong: a file that was replaced by another with the same size and times
/// (a copy that kept the dates, a file rewritten in place with the dates put back) looks the same;
/// on a share the client may answer from its cache for a few seconds, so a change that just
/// happened is not seen yet; a file that another app rewrote in place looks different although
/// it is the same file (the picture is then loaded again, which is right, since its content
/// changed too). Between the check and the trash there is a moment nothing guards.
struct FileStamp: Equatable, Sendable {
    let size: Int64
    let modified: timespec
    let created: timespec
    /// The disk and the file's number; nil on a share.
    let number: [UInt64]?

    enum Verdict: Equatable, Sendable {
        /// The file at the name is the one the stamp was taken of.
        case same
        /// Another file is there now, or none.
        case differs
        /// It could not be found out (the disk did not answer in time, no stamp was taken, an error).
        case unknown
    }

    static func == (a: FileStamp, b: FileStamp) -> Bool {
        a.size == b.size && a.modified.tv_sec == b.modified.tv_sec && a.modified.tv_nsec == b.modified.tv_nsec
            && a.created.tv_sec == b.created.tv_sec && a.created.tv_nsec == b.created.tv_nsec && a.number == b.number
    }

    struct Errno: Error, Equatable, Sendable {
        let code: Int32
        init(_ code: Int32) { self.code = code }
    }

    /// Looks at the file now. Blocks while the disk does not answer: call it off the main thread
    /// (`take(_:)` and `verdict(of:against:)` do).
    nonisolated static func look(_ url: URL) -> Result<FileStamp, Errno> {
        // The file is opened, not just looked up: a share answers a look-up from its cache.
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return .failure(Errno(errno)) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0 else { return .failure(Errno(errno)) }
        guard (info.st_mode & S_IFMT) == S_IFREG else { return .failure(Errno(EINVAL)) }
        var disk = statfs()
        let local = fstatfs(fd, &disk) == 0 && (disk.f_flags & UInt32(MNT_LOCAL)) != 0
        return .success(FileStamp(size: Int64(info.st_size), modified: info.st_mtimespec, created: info.st_birthtimespec,
                                  number: local ? [UInt64(info.st_dev), UInt64(info.st_ino)] : nil))
    }

    /// The stamp of the file as it is now, nil when it cannot be read. Off the main thread.
    static func take(_ url: URL) async -> FileStamp? {
        await withCheckedContinuation { (c: CheckedContinuation<FileStamp?, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                if case .success(let stamp) = look(url) { c.resume(returning: stamp) } else { c.resume(returning: nil) }
            }
        }
    }

    /// The verdict by the stamp, ready now (see `verdict(of:against:timeout:)`).
    nonisolated static func judge(_ url: URL, against stamp: FileStamp) -> Verdict {
        switch look(url) {
        case .success(let now): return now == stamp ? .same : .differs
        case .failure(let error): return error.code == ENOENT || error.code == ENOTDIR ? .differs : .unknown
        }
    }

    /// Is the file at `url` still the one `stamp` was taken of? Asked off the main thread, and
    /// answered `.unknown` after `timeout` when a share does not answer (the call itself goes on
    /// in its thread until the disk lets it go).
    static func verdict(of url: URL, against stamp: FileStamp?, timeout: TimeInterval = 5) async -> Verdict {
        guard let stamp else { return .unknown }
        return await withCheckedContinuation { (c: CheckedContinuation<Verdict, Never>) in
            let once = Once(c)
            DispatchQueue.global(qos: .userInitiated).async { once.resume(judge(url, against: stamp)) }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout) { once.resume(.unknown) }
        }
    }

    /// Does the path exist? Off the main thread; `true` when the disk does not answer in time.
    static func exists(_ url: URL, timeout: TimeInterval = 5) async -> Bool {
        await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            let once = Once(c)
            DispatchQueue.global(qos: .userInitiated).async { once.resume(FileManager.default.fileExists(atPath: url.path)) }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout) { once.resume(true) }
        }
    }

    /// Resumes a continuation once, whichever of two callers comes first.
    private final class Once<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T, Never>?
        init(_ c: CheckedContinuation<T, Never>) { continuation = c }
        func resume(_ value: T) {
            lock.lock()
            let c = continuation
            continuation = nil
            lock.unlock()
            c?.resume(returning: value)
        }
    }
}

/// Hands a stamp taken on a worker thread back to the caller.
final class StampBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: FileStamp?
    var value: FileStamp? {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
