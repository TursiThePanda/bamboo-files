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
        /// Another file is there now.
        case differs
        /// There is no file at the name, and that is certain (BAM-154): the folder is there and
        /// answers, and the name is not in it. Never said for a disk or share that is gone.
        case gone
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

    /// What the folder of a file that cannot be opened looks like.
    enum Parent: Equatable, Sendable {
        /// A folder that answers.
        case reachable
        /// A folder that is a leftover of a disk or share that is no longer mounted (an empty
        /// directory in /Volumes).
        case hollowMount
        /// Missing, not a folder, or no answer.
        case unusable
    }

    /// Was the file really deleted? Only when the system says there is no such file (ENOENT) while
    /// its folder is there and answers. A disk that was ejected or a share that stopped answering
    /// takes the folder with it, or leaves an empty one: then nothing is known.
    nonisolated static func failure(_ code: Int32, parent: Parent) -> Verdict {
        if code == ENOENT { return parent == .reachable ? .gone : .unknown }
        return code == ENOTDIR ? .differs : .unknown
    }

    /// Is `path` an empty mount point left behind: a directory directly in /Volumes that is on the
    /// same disk as /Volumes itself?
    nonisolated static func isHollowMount(path: String, device: UInt64, parentDevice: UInt64) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        return parts.count == 2 && parts[0] == "Volumes" && device == parentDevice
    }

    /// Looks at the folder of `url`. Off the main thread.
    nonisolated static func parent(of url: URL) -> Parent {
        let folder = url.deletingLastPathComponent().standardizedFileURL
        var info = stat()
        guard stat(folder.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR else { return .unusable }
        var above = stat()
        if stat(folder.deletingLastPathComponent().path, &above) == 0,
           isHollowMount(path: folder.path, device: UInt64(info.st_dev), parentDevice: UInt64(above.st_dev)) { return .hollowMount }
        return .reachable
    }

    /// Why a look at the file failed, as a verdict.
    nonisolated static func judge(failure error: Errno, of url: URL) -> Verdict {
        // A link whose target is out of reach (ejected disk, silent share) fails with ENOENT too, in a
        // folder that answers: if the name itself is there, nothing is known about the target.
        var link = stat()
        if error.code == ENOENT, lstat(url.path, &link) == 0 { return .unknown }
        return failure(error.code, parent: error.code == ENOENT ? parent(of: url) : .unusable)
    }

    /// The verdict by the stamp, ready now (see `verdict(of:against:timeout:)`).
    nonisolated static func judge(_ url: URL, against stamp: FileStamp) -> Verdict {
        switch look(url) {
        case .success(let now): return now == stamp ? .same : .differs
        case .failure(let error): return judge(failure: error, of: url)
        }
    }

    /// Is the file at `url` still the one `stamp` was taken of? Asked off the main thread, and
    /// answered `.unknown` after `timeout` when a share does not answer (the call itself goes on
    /// in its thread until the disk lets it go).
    static func verdict(of url: URL, against stamp: FileStamp?, timeout: TimeInterval = 5) async -> Verdict {
        return await withCheckedContinuation { (c: CheckedContinuation<Verdict, Never>) in
            let once = Once(c)
            DispatchQueue.global(qos: .userInitiated).async {
                if let stamp { once.resume(judge(url, against: stamp)); return }
                // No stamp was taken (the picture did not decode in time): a file that is gone is still seen.
                if case .failure(let error) = look(url) { once.resume(judge(failure: error, of: url)) } else { once.resume(.unknown) }
            }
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

    /// May the file at `url` be deleted for good now, after the person was asked? Only when it is
    /// still the one the question was about (BAM-154): a share can be changed by another computer
    /// while the question is open. Blocks: call it off the main thread.
    nonisolated static func mayDelete(_ url: URL, stamp: FileStamp?) -> Bool {
        guard let stamp else { return false }
        return judge(url, against: stamp) == .same
    }

    /// Has the file certainly gone? Only when its folder answers and the name is not in it (`.gone`):
    /// a disk that was ejected or a share that does not answer says nothing (BAM-155), and a file
    /// that is there is not gone. Off the main thread; waits `timeout` at most.
    static func vanished(_ url: URL, timeout: TimeInterval = 5) async -> Bool {
        await verdict(of: url, against: nil, timeout: timeout) == .gone
    }

    /// Deletes for good what the person agreed to delete, but only the items that `stillSame` still
    /// vouches for (nil: all). The rest are kept and named: they were changed, replaced, gone or not
    /// reachable, which cannot be told apart here (BAM-155). Blocks: call it off the main thread.
    /// `watch` hears of every file and can stop the work; what it stopped is in none of the lists.
    nonisolated static func removeChecked(_ urls: [URL], stillSame: (@Sendable (URL) -> Bool)?, watch: DeleteWatch? = nil)
        -> (deleted: [URL], kept: [String], failed: [(url: URL, error: Error)]) {
        var deleted: [URL] = [], kept: [String] = []
        var failed: [(url: URL, error: Error)] = []
        // A file manager of its own: a delegate on the shared one would hear of every delete in the app.
        let files = FileManager()
        files.delegate = watch
        watch?.count(urls)
        for url in urls {
            if watch?.stopped == true { break }
            if let disk = MountTable.disk(at: url) { failed.append((url, MountedDisk(name: disk))); continue }
            if let stillSame, !stillSame(url) { kept.append(url.lastPathComponent); continue }
            do { try files.removeItem(at: url); deleted.append(url) } catch {
                if watch?.stopped != true { failed.append((url, error)) }
            }
        }
        return (deleted, kept, failed)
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

/// Follows a delete file by file and stops it. Used by one worker thread at a time.
final class DeleteWatch: NSObject, FileManagerDelegate, @unchecked Sendable {
    /// Files and folders to delete, the chosen items and all that is in them.
    private(set) var total = 0
    private(set) var done = 0
    private(set) var stopped = false
    private let isCancelled: () -> Bool
    private let report: (_ done: Int, _ total: Int, _ name: String) -> Void

    init(isCancelled: @escaping () -> Bool, report: @escaping (_ done: Int, _ total: Int, _ name: String) -> Void) {
        self.isCancelled = isCancelled
        self.report = report
    }

    /// Links are counted as themselves; what they point to is not deleted.
    fileprivate func count(_ urls: [URL]) {
        for url in urls where MountTable.disk(at: url) == nil {
            total += 1
            guard let inside = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, errorHandler: { _, _ in true }) else { continue }
            while autoreleasepool(invoking: { inside.nextObject() != nil }) {
                if isCancelled() { stopped = true; return }
                total += 1
            }
        }
    }

    /// Asked for a folder before its content, and for each file right before it goes.
    func fileManager(_ fileManager: FileManager, shouldRemoveItemAt URL: URL) -> Bool {
        if stopped || isCancelled() { stopped = true; return false }
        done += 1
        report(done, total, URL.lastPathComponent)
        return true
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

/// The files a trash, move or rename of the image viewer is working on (BAM-154). Only these wait;
/// the other pictures go on working while one is copied to another disk.
struct BusyFiles: Equatable, Sendable {
    private var files: Set<URL> = []

    /// Marks the file busy; false when it already was.
    mutating func begin(_ url: URL) -> Bool { files.insert(url).inserted }

    mutating func end(_ url: URL) { files.remove(url) }

    func contains(_ url: URL) -> Bool { files.contains(url) }
}
