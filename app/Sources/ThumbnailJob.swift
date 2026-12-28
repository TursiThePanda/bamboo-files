import Foundation

/// BAM-147: a callback-style job (a Quick Look thumbnail request) that ends exactly once: when it
/// answers, when the caller is cancelled (the job is cancelled too), or when `timeout` runs out
/// (the job is cancelled, the answer is nil). It never waits for a job that does not come back,
/// so the slot the caller holds in an `AsyncGate` is always freed: one stuck file on a sleeping
/// share cannot keep a slot for good.
/// `start` begins the job, gives it the completion to call, and returns how to cancel it.
func cancellableJob<T: Sendable>(timeout: TimeInterval,
                                 start: @Sendable (@escaping @Sendable (T?) -> Void) -> (@Sendable () -> Void)) async throws -> T? {
    let state = JobState<T>()
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<T?, Error>) in
            if !state.install(c) { return }   // cancelled before it began; install resumed it
            let cancel = start { state.finish(.success($0), cancelJob: false) }
            state.setCancel(cancel)
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { state.finish(.success(nil), cancelJob: true) }
        }
    } onCancel: {
        state.finish(.failure(CancellationError()), cancelJob: true)
    }
}

private final class JobState<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T?, Error>?
    private var cancel: (@Sendable () -> Void)?
    private var ended = false
    /// Only a result nobody waited for yet. The timer of `cancellableJob` holds this object until `timeout`: a result kept
    /// here stayed in memory all that time, a megabyte for each folder preview that was scrolled past.
    private var early: Result<T?, Error>?

    /// False when the job was already ended (cancelled) before the continuation arrived.
    func install(_ c: CheckedContinuation<T?, Error>) -> Bool {
        lock.lock()
        if let result = early {
            early = nil
            lock.unlock()
            c.resume(with: result)
            return false
        }
        continuation = c
        lock.unlock()
        return true
    }

    func setCancel(_ f: @escaping @Sendable () -> Void) {
        lock.lock()
        let already = ended
        if !already { cancel = f }
        lock.unlock()
        if already { f() }   // ended while starting: cancel what just began
    }

    func finish(_ result: Result<T?, Error>, cancelJob: Bool) {
        lock.lock()
        if ended { lock.unlock(); return }
        ended = true
        let c = continuation
        if c == nil { early = result }
        continuation = nil
        let f = cancelJob ? cancel : nil
        cancel = nil
        lock.unlock()
        f?()
        c?.resume(with: result)
    }
}
