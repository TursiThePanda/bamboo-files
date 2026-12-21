import AppKit

/// Escape for one window, independent of SwiftUI focus: a local key monitor that lives as long as
/// the window. SwiftUI's hidden-button shortcut did not reach the key (BAM-133).
@MainActor
final class EscapeUp {
    private var monitor: Any?
    private var closing: NSObjectProtocol?

    /// `action` goes one level up; it does nothing at the top. Escape is consumed either way, so
    /// it never beeps.
    init(window: NSWindow, action: @escaping @MainActor () -> Void) {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak window] event in
            guard let window, event.window === window, Self.takes(event, in: window) else { return event }
            MainActor.assumeIsolated { action() }
            return nil
        }
        closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let closing { NotificationCenter.default.removeObserver(closing) }
        closing = nil
    }

    /// Plain Escape that nobody inside the window wants: not while a sheet is open, not while a
    /// text field is being edited (Escape ends that), not while an input method composes.
    static func takes(_ event: NSEvent, in window: NSWindow) -> Bool {
        guard event.keyCode == 53,
              event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.function, .numericPad]).isEmpty
        else { return false }
        if window.attachedSheet != nil { return false }
        if let text = window.firstResponder as? NSTextView, text.isEditable || text.hasMarkedText() { return false }
        return true
    }
}
