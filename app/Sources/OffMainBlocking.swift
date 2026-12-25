import Foundation

private final class Cancelled: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var value: Bool { lock.lock(); defer { lock.unlock() }; return flag }
    func set() { lock.lock(); flag = true; lock.unlock() }
}

/// Like `offMain`, but on a Dispatch thread instead of the cooperative pool of Swift concurrency.
/// BAM-31: the decoder client waits for XPC answers (semaphores, locks); doing that on the
/// cooperative pool, which has about one thread per core, let a strip of thumbnails take every
/// thread, so nothing could run to end the wait. Work that blocks on another process goes here.
/// Work that has not started when the caller is cancelled is skipped; once started it runs to the
/// end (`Task.isCancelled` does not see the caller there).
func offMainBlocking<T: Sendable>(qos: DispatchQoS.QoSClass = .userInitiated, _ work: @escaping @Sendable () throws -> T) async throws -> T {
    let cancelled = Cancelled()
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<T, Error>) in
            DispatchQueue.global(qos: qos).async {
                if cancelled.value { c.resume(throwing: CancellationError()); return }
                c.resume(with: Result { try work() })
            }
        }
    } onCancel: { cancelled.set() }
}

/// The same for work that can stop early: it is given a question whether the caller was cancelled.
func offMainBlocking<T: Sendable>(qos: DispatchQoS.QoSClass = .userInitiated, stoppable work: @escaping @Sendable (_ cancelled: @escaping @Sendable () -> Bool) throws -> T) async throws -> T {
    let cancelled = Cancelled()
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<T, Error>) in
            DispatchQueue.global(qos: qos).async {
                if cancelled.value { c.resume(throwing: CancellationError()); return }
                c.resume(with: Result { try work { cancelled.value } })
            }
        }
    } onCancel: { cancelled.set() }
}

/// BAM-134: an async semaphore. A waiter holds no thread (a blocking semaphore wait would hold one
/// per row, and a folder of pictures has more rows than the cooperative pool or Dispatch's global
/// queues have threads). A waiter that is cancelled leaves the line at once.
final class AsyncGate: @unchecked Sendable {
    private let lock = NSLock()
    private var free: Int
    private var next: UInt64 = 0
    private var waiters: [(id: UInt64, continuation: CheckedContinuation<Void, Error>)] = []

    init(slots: Int) { free = slots }

    /// Runs `work` once a slot is free; throws CancellationError, without running it, when the
    /// caller is cancelled while it waits.
    func run<T: Sendable>(_ work: @Sendable () async throws -> T) async throws -> T {
        try await acquire()
        defer { release() }
        return try await work()
    }

    private func acquire() async throws {
        let id = lock.withLock { () -> UInt64 in next += 1; return next }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                lock.lock()
                if Task.isCancelled {
                    lock.unlock()
                    c.resume(throwing: CancellationError())
                } else if free > 0 {
                    free -= 1
                    lock.unlock()
                    c.resume()
                } else {
                    waiters.append((id, c))
                    lock.unlock()
                }
            }
        } onCancel: {
            lock.lock()
            let at = waiters.firstIndex { $0.id == id }
            let gone = at.map { waiters.remove(at: $0) }
            lock.unlock()
            gone?.continuation.resume(throwing: CancellationError())
        }
    }

    private func release() {
        lock.lock()
        if waiters.isEmpty {
            free += 1
            lock.unlock()
        } else {
            let first = waiters.removeFirst()
            lock.unlock()
            first.continuation.resume()   // the slot goes to the next in line
        }
    }
}
