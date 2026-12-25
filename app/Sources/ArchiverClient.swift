import Foundation

/// The app's side of "Bamboo Archiver.xpc" (DESIGN.md "7-Zip in a sandbox"). 7-Zip parses the
/// archive there, in a sandbox that has no path to open, only the descriptors passed here, and
/// unpacks into the service's own container. The app then moves the result out and treats it as
/// untrusted. Calls block: use them off the main thread (the copy queue's worker is one).
final class ArchiverSession: @unchecked Sendable {
    enum Outcome {
        case done(output: URL)
        case needsPassword
        case cancelled
        case failed(String)
    }

    private let id = UUID().uuidString
    private let connection: NSXPCConnection
    private let lock = NSLock()
    private var dead = false
    /// Why the last prepare failed (the step and errno), for the tests.
    private(set) var lastError = ""

    /// Opens the connection. nil if the service cannot be reached.
    init() {
        connection = NSXPCConnection(serviceName: AppIdentity.sub("archiver"))
        connection.remoteObjectInterface = NSXPCInterface.archiver()
        connection.resume()
    }

    deinit { connection.invalidate() }

    /// The files of an archive as read-only handles: regular files only (never a pipe or a device).
    static func handles(for archive: URL) -> (names: [String], files: [FileHandle])? {
        var names: [String] = [], files: [FileHandle] = []
        for url in ArchiveFormat.parts(of: archive) {
            let fd = Darwin.open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { return nil }
            var st = stat()
            guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { Darwin.close(fd); return nil }
            names.append(url.lastPathComponent)
            files.append(FileHandle(fileDescriptor: fd, closeOnDealloc: true))
        }
        return names.isEmpty ? nil : (names, files)
    }

    private final class Box<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: T?
        var value: T? { lock.lock(); defer { lock.unlock() }; return stored }
        func set(_ v: T) { lock.lock(); stored = v; lock.unlock() }
    }

    /// One call to the service. nil when the service failed, was killed, or `cancelled` said stop
    /// (`onCancel` runs once then, and the wait goes on until the service answers).
    private func call<T: Sendable>(cancelled: (() -> Bool)? = nil, _ body: (ArchiverProtocol, @escaping @Sendable (T) -> Void) -> Void) -> T? {
        let sem = DispatchSemaphore(value: 0)
        let box = Box<T>()
        guard let proxy = connection.remoteObjectProxyWithErrorHandler({ [weak self] _ in
            self?.markDead(); sem.signal()
        }) as? ArchiverProtocol else { return nil }
        body(proxy) { value in box.set(value); sem.signal() }
        var sentCancel = false
        while sem.wait(timeout: .now() + 0.05) == .timedOut {
            if !sentCancel, cancelled?() == true {
                sentCancel = true
                (connection.remoteObjectProxy as? ArchiverProtocol)?.cancel(session: id)
            }
        }
        return box.value
    }

    private func markDead() { lock.lock(); dead = true; lock.unlock() }

    /// Hands the archive (all parts of a split set) to the service.
    func prepare(_ archive: URL, cancelled: (() -> Bool)? = nil) -> Bool {
        guard let (names, files) = Self.handles(for: archive) else { lastError = "cannot open \(archive.path): errno \(errno)"; return false }
        let error: String? = call(cancelled: cancelled) { p, done in p.prepare(session: id, names: names, parts: files) { done($0) } }
        withExtendedLifetime(files) {}
        lastError = error ?? "the archive service did not answer"
        return error == ""
    }

    /// True when a password is needed; nil when the service could not tell.
    func isEncrypted() -> Bool? { call { p, done in p.isEncrypted(session: id) { done($0) } } }

    func extract(tool: Int = ArchiverTool.sevenZip, password: String?, cancelled: @escaping () -> Bool) -> Outcome {
        typealias Reply = (status: Int, message: String, output: String)
        let r: Reply? = call(cancelled: cancelled) { p, done in
            p.extract(session: id, tool: tool, password: password) { done(($0, $1, $2)) }
        }
        guard let r else { return cancelled() ? .cancelled : .failed(String(localized: "The archive service stopped. Try again.")) }
        switch r.status {
        case ArchiverStatus.done: return .done(output: URL(fileURLWithPath: r.output))
        case ArchiverStatus.password: return .needsPassword
        case ArchiverStatus.cancelled: return .cancelled
        default: return .failed(r.message)
        }
    }

    /// Deletes the service's folder of this session.
    func close() {
        (connection.remoteObjectProxy as? ArchiverProtocol)?.close(session: id)
        connection.invalidate()
    }
}
