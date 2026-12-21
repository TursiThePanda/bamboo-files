import AppKit

extension NSAlert {
    /// The keys of the buttons, in one place. A button has one key, so a button that is not named
    /// here has none. Escape always goes to `cancel`; Return goes to `returnButton`, or to nothing
    /// where no answer may be taken for granted (a delete that cannot be undone, a certificate
    /// nobody compared). Call after the buttons are added.
    func assignKeys(returnButton: Int?, cancel: Int?) {
        for (i, button) in buttons.enumerated() {
            button.keyEquivalent = i == returnButton ? "\r" : i == cancel ? "\u{1b}" : ""
        }
    }
}

extension NSAlert {
    /// For a question where nothing may be taken for granted: Return and Escape both press the
    /// button at `cancel`, which then is the default button (the accent colour and the focus ring
    /// say the same thing the keys do). No other button has a key, so Return can never press the
    /// one that deletes. A button has one key, so Escape goes to a button of its own with no size
    /// that presses Cancel. Call after the buttons are added and the alert has its window.
    func cancelOnReturnAndEscape(cancel: Int) {
        assignKeys(returnButton: cancel, cancel: nil)
        guard buttons.indices.contains(cancel) else { return }
        let escape = NSButton(frame: .zero)
        escape.isTransparent = true
        escape.refusesFirstResponder = true
        escape.keyEquivalent = "\u{1b}"
        escape.target = buttons[cancel]
        escape.action = #selector(NSButton.performClick(_:))
        escape.setAccessibilityElement(false)
        window.contentView?.addSubview(escape)
    }
}

/// The question before something is deleted for good. Only one is open at a time: a second request
/// (a menu action that fires twice, a key that arrives late) is refused instead of stacking a
/// second dialog on the first. The first button is the destructive one; focus starts on Cancel, so
/// neither Return nor the space bar can reach Delete without Tab.
@MainActor
enum DestructiveAsk {
    private(set) static var isOpen = false

    /// True only if the person pressed the first button. `run` is a seam for tests.
    static func confirm(_ alert: NSAlert, run: (NSAlert) -> NSApplication.ModalResponse = { $0.runModal() }) -> Bool {
        guard !isOpen, alert.buttons.count >= 2 else { return false }
        isOpen = true
        defer { isOpen = false }
        alert.layout()
        alert.cancelOnReturnAndEscape(cancel: 1)
        alert.buttons[0].hasDestructiveAction = true
        alert.window.initialFirstResponder = alert.buttons[1]
        alert.window.makeFirstResponder(alert.buttons[1])
        return run(alert) == .alertFirstButtonReturn
    }
}
