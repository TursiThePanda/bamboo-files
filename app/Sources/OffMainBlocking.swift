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
