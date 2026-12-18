import AppKit

/// Spring-loaded folders: a drag held over a folder opens it, as in Finder. The views tell it
/// which folder the drag is over; after a pause it calls `open` unless the drag moved on.
@MainActor
final class SpringLoader {
    static let delay: TimeInterval = 0.9

    private var target: URL?
    private var timer: Timer?

    /// `folder` is what the drag is over now (nil: nothing that opens). Asking again for the
    /// same folder keeps the running timer, so a drag that is held still is not restarted.
    /// `stillOver` is asked when the timer fires: a drag that left without a message (dropped
    /// elsewhere, cancelled) must not open anything.
    func hover(_ folder: URL?, stillOver: @escaping @MainActor () -> Bool, open: @escaping @MainActor (URL) -> Void) {
        guard let folder else { cancel(); return }
        if folder == target, timer != nil { return }
        cancel()
        target = folder
        // `.common`: while a drag session runs the run loop is in the dragging mode, where a
        // `scheduledTimer` (default mode only) is not guaranteed to fire.
        let t = Timer(timeInterval: Self.delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.cancel()
                guard NSEvent.pressedMouseButtons & 1 != 0, stillOver() else { return }
                open(folder)
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// The drag left `folder`. Stops the timer only if it is still for that folder: moving from
    /// one folder to the next can report the new one before the old one's "left".
    func leave(_ folder: URL) {
        if target == folder { cancel() }
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
        target = nil
    }
}
