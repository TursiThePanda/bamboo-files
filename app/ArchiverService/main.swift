import Foundation

/// One unpacking: a folder in the container with the archive clone ("in") and the output ("out").
final class Session: @unchecked Sendable {
    let root: URL
    var archive: URL?
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    init(root: URL) { self.root = root }
    var input: URL { root.appendingPathComponent("in") }
    var output: URL { root.appendingPathComponent("out") }

    func attach(_ p: Process) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if cancelled { return false }
        process = p
        return true
    }
    func detach() { lock.lock(); process = nil; lock.unlock() }
    var wasCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func cancel() {
        lock.lock(); defer { lock.unlock() }
        cancelled = true
        if let p = process, p.isRunning { kill(p.processIdentifier, SIGKILL) }
    }
}

enum Sessions {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var all: [String: Session] = [:]
    static let base = FileManager.default.temporaryDirectory.appendingPathComponent("bamboo-archiver")

    static func create(_ id: String) -> Session? {
        // The id comes over XPC from the app, but is still used in a path: only a UUID is accepted.
        guard UUID(uuidString: id) != nil else { return nil }
        let s = Session(root: base.appendingPathComponent(id))
        do {
            try FileManager.default.createDirectory(at: s.input, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: s.output, withIntermediateDirectories: true)
        } catch { return nil }
        lock.lock(); all[id] = s; lock.unlock()
        return s
    }
    static func get(_ id: String) -> Session? { lock.lock(); defer { lock.unlock() }; return all[id] }
    static func remove(_ id: String) {
        lock.lock(); let s = all.removeValue(forKey: id); lock.unlock()
        s?.cancel()
        if let s { ReadOnlyTree.remove(s.root) }
    }
    /// Leftovers of a service that was killed.
    static func sweep() { ReadOnlyTree.remove(base) }
}

enum Clone {
    /// A file name that stays in the folder: no slash, not empty, not "." or "..".
    static func safe(_ name: String) -> Bool {
        !name.isEmpty && !name.contains("/") && !name.contains("\0") && name != "." && name != ".."
    }

    /// Copies the file behind `fd` into `dir/name`: an APFS clone when possible, else a plain copy.
    /// nil when it worked, else the failing step and errno. A plain copy stops when `cancelled` says so.
    static func into(_ dir: URL, name: String, from fd: Int32, cancelled: () -> Bool) -> String? {
        func fail(_ step: String) -> String { "\(step): errno \(errno) (\(String(cString: strerror(errno))))" }
        guard safe(name) else { return "unsafe file name" }
        var st = stat()
        guard fstat(fd, &st) == 0 else { return fail("fstat on the received descriptor") }
        guard (st.st_mode & S_IFMT) == S_IFREG else { return "the received descriptor is not a regular file" }
        let dirFD = Darwin.open(dir.path, O_RDONLY | O_DIRECTORY)
        guard dirFD >= 0 else { return fail("open the session folder \(dir.path)") }
        defer { Darwin.close(dirFD) }
        if fclonefileat(fd, dirFD, name, 0) == 0 { return nil }
        let cloneError = fail("fclonefileat")
        // From another disk: a copy, which must not fill this one before it fails.
        var disk = statfs()
        if fstatfs(dirFD, &disk) == 0, UInt64(max(0, st.st_size)) > UInt64(disk.f_bavail) * UInt64(disk.f_bsize) { return ArchiverStatus.noSpace }
        let out = openat(dirFD, name, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard out >= 0 else { return cloneError + "; copy: " + fail("openat") }
        defer { Darwin.close(out) }
        var buffer = [UInt8](repeating: 0, count: 1 << 20)
        var offset: off_t = 0
        while true {
            if cancelled() { return "cancelled" }
            let n = pread(fd, &buffer, buffer.count, offset)
            if n < 0 { return cloneError + "; copy: " + fail("pread") }
            if n == 0 { return nil }
            var written = 0
            while written < n {
                let w = buffer.withUnsafeBytes { write(out, $0.baseAddress! + written, n - written) }
                if w <= 0 { return cloneError + "; copy: " + fail("write") }
                written += w
            }
            offset += off_t(n)
        }
    }
}

final class Archiver: NSObject, ArchiverProtocol, @unchecked Sendable {
    /// The sessions of this connection: only they end when it does (other jobs have their own).
    private let mine = NSLock()
    private var ids: Set<String> = []
    func closeAll() {
        mine.lock(); let all = ids; ids = []; mine.unlock()
        all.forEach(Sessions.remove)
    }
    /// 7-Zip next to this program, signed to inherit the sandbox.
    static let sevenZip = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/7zz").path
    /// A bomb must not fill the disk: below this much free space 7-Zip is stopped.
    static let floorBytes: Int64 = 2 << 30

    func prepare(session id: String, names: [String], parts: [FileHandle], reply: @escaping @Sendable (String) -> Void) {
        guard !names.isEmpty, names.count == parts.count, names.count <= 999 else {
            reply("received \(parts.count) handles for \(names.count) names"); return
        }
        guard let s = Sessions.create(id) else { reply("cannot create the session folder in \(Sessions.base.path)"); return }
        mine.lock(); ids.insert(id); mine.unlock()
        // Not on the connection's queue: a copy from a slow disk takes minutes, and `cancel` must get through (#11).
        DispatchQueue.global().async {
            for (name, part) in zip(names, parts) {
                if let error = Clone.into(s.input, name: name, from: part.fileDescriptor, cancelled: { s.wasCancelled }) {
                    Sessions.remove(id); reply(error); return
                }
            }
            s.archive = s.input.appendingPathComponent(names[0])
            reply("")
        }
    }

    // These two answer from a background queue: the connection delivers calls one at a time, and
    // `cancel` must get through while an extraction runs.
    func isEncrypted(session id: String, reply: @escaping @Sendable (Bool) -> Void) {
        guard let s = Sessions.get(id), let archive = s.archive else { reply(false); return }
        DispatchQueue.global().async {
            // No -p: 7-Zip reads a password from stdin when it needs one; an empty stdin makes it give up.
            let r = self.run(s, Archiver.sevenZip, ["l", "-slt", "--", archive.path], input: nil)
            reply(["Encrypted = +", "Cannot open encrypted archive", "Break signaled", "Wrong password"].contains { r.text.contains($0) })
        }
    }

    func extract(session id: String, tool: Int, password: String?, reply: @escaping @Sendable (Int, String, String) -> Void) {
        guard let s = Sessions.get(id), let archive = s.archive else { reply(ArchiverStatus.failed, "No archive", ""); return }
        DispatchQueue.global().async {
            // A retry with another password starts from an empty folder: a wrong one can leave broken files.
            for item in (try? FileManager.default.contentsOfDirectory(at: s.output, includingPropertiesForKeys: nil)) ?? [] {
                ReadOnlyTree.remove(item)
            }
            let r: (status: Int32, text: String)
            switch tool {
            case ArchiverTool.ditto: r = self.run(s, "/usr/bin/ditto", ["-x", "-k", archive.path, s.output.path], input: nil)
            case ArchiverTool.tar: r = self.run(s, "/usr/bin/tar", ["-x", "-f", archive.path, "-C", s.output.path], input: nil)
            default: r = self.run(s, Archiver.sevenZip, ["x", "-y", "-bso0", "-bsp0", "-snld20", "-o" + s.output.path, "--", archive.path], input: password)
            }
            // -snld20: links as they were stored, also those that lead out of the archive, as tar and
            // ditto do it. Without it 7-Zip leaves an empty file in place of such a link and calls the
            // whole archive broken (#51). It makes the links last, so nothing is written through them.
            if tool == ArchiverTool.sevenZip, r.status == 0 { Archiver.restoreAbsoluteLinks(in: s.output) }
            // The switch lifts 7-Zip's check of hard links too, and one that leads out would hand over
            // a file that is not from the archive. Such an archive is refused whole.
            if r.status == 0, Archiver.sharesFileOutside(s.output) {
                reply(ArchiverStatus.failed, "The archive holds a hard link to a file outside of it.", ""); return
            }
            if s.wasCancelled { reply(ArchiverStatus.cancelled, "", ""); return }
            if r.status == 0 { reply(ArchiverStatus.done, "", s.output.path); return }
            if r.text.localizedCaseInsensitiveContains("wrong password") { reply(ArchiverStatus.password, r.text, ""); return }
            reply(ArchiverStatus.failed, r.text.isEmpty ? "extraction failed (\(r.status))" : r.text, "")
        }
    }

    /// True when a file in `folder` has more names (hard links) than are found in it. Those within the
    /// archive are fine: RAR and tar keep them.
    static func sharesFileOutside(_ folder: URL) -> Bool {
        var names: [ino_t: (found: Int, all: Int)] = [:]
        guard let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return false }
        for case let item as URL in walk {
            var info = stat()
            guard lstat(item.path, &info) == 0 else { return true }
            guard (info.st_mode & S_IFMT) != S_IFDIR, info.st_nlink > 1 else { continue }
            names[info.st_ino, default: (0, Int(info.st_nlink))].found += 1
        }
        return names.values.contains { $0.found < $0.all }
    }

    /// 7-Zip puts the folder it unpacks into before the target of an absolute link: "/etc/hosts" came
    /// out as a link into this container, which is deleted a moment later. The stored target again.
    static func restoreAbsoluteLinks(in folder: URL) {
        let fm = FileManager.default
        let tops = Set([folder.path, folder.resolvingSymlinksInPath().path, folder.path.withCString { p -> String in
            guard let real = realpath(p, nil) else { return folder.path }
            defer { free(real) }
            return String(cString: real)
        }])
        guard let walk = fm.enumerator(at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey]) else { return }
        for case let item as URL in walk {
            guard (try? item.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true,
                  let target = try? fm.destinationOfSymbolicLink(atPath: item.path),
                  let top = tops.first(where: { target.hasPrefix($0 + "/") }) else { continue }
            guard (try? fm.removeItem(at: item)) != nil else { continue }
            try? fm.createSymbolicLink(atPath: item.path, withDestinationPath: String(target.dropFirst(top.count)))
        }
    }

    func cancel(session id: String) { Sessions.get(id)?.cancel() }
    func close(session id: String) { Sessions.remove(id) }

#if ARCHIVER_TESTING
    func probe(path: String, reply: @escaping @Sendable (Bool, Bool) -> Void) {
        let r = Darwin.open(path, O_RDONLY)
        if r >= 0 { Darwin.close(r) }
        let w = Darwin.open(path + ".bamboo-probe", O_WRONLY | O_CREAT, 0o600)
        if w >= 0 { Darwin.close(w); unlink(path + ".bamboo-probe") }
        reply(r >= 0, w >= 0)
    }
#endif

    private func run(_ s: Session, _ tool: String, _ arguments: [String], input: String?) -> (status: Int32, text: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = arguments
        let err = Pipe(), out = Pipe(), stdin = Pipe()
        p.standardError = err
        p.standardOutput = out
        p.standardInput = stdin
        guard s.attach(p) else { return (-1, "") }
        defer { s.detach() }
        do { try p.run() } catch { return (-1, error.localizedDescription) }
        if let input { stdin.fileHandleForWriting.write(Data((input + "\n").utf8)) }
        try? stdin.fileHandleForWriting.close()
        nonisolated(unsafe) var errData = Data()
        nonisolated(unsafe) var outData = Data()
        let group = DispatchGroup()
        group.enter()
        Thread { errData = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }.start()
        group.enter()
        Thread { outData = out.fileHandleForReading.readDataToEndOfFile(); group.leave() }.start()
        // The disk floor: watched while it runs.
        while p.isRunning {
            if let free = try? s.root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage,
               free < Archiver.floorBytes {
                kill(p.processIdentifier, SIGKILL)
                p.waitUntilExit(); group.wait()
                return (-1, "The disk is nearly full")
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        p.waitUntilExit()
        group.wait()
        // `l -slt` writes its answer to stdout; the messages we match on may be on either.
        let text = (String(data: outData, encoding: .utf8) ?? "") + "\n" + (String(data: errData, encoding: .utf8) ?? "")
        return (p.terminationStatus, text.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

final class Delegate: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        c.exportedInterface = NSXPCInterface.archiver()
        let archiver = Archiver()
        c.exportedObject = archiver
        // When the app goes away (or crashes), whatever it left running stops and is deleted.
        c.invalidationHandler = { archiver.closeAll() }
        c.interruptionHandler = { archiver.closeAll() }
        c.resume()
        return true
    }
}

Sessions.sweep()
let delegate = Delegate()
let listener = NSXPCListener.service()
listener.delegate = delegate
listener.resume()
