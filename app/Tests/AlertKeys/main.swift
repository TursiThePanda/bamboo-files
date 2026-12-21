import AppKit

// Run with scripts/test.sh. Compiled together with app/Sources/AlertKeys.swift only.
// The dialog is never shown: `run` stands in for runModal and looks at the alert instead.

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

@MainActor func makeAlert() -> NSAlert {
    let alert = NSAlert()
    alert.messageText = "Delete “a.txt” for good?"
    alert.addButton(withTitle: "Delete")
    alert.addButton(withTitle: "Cancel")
    return alert
}

func key(_ chars: String, code: UInt16) -> NSEvent? {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                     context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)
}

MainActor.assumeIsolated {
    _ = NSApplication.shared

    // Keys and focus while the question is open.
    var seen = false
    let answer = DestructiveAsk.confirm(makeAlert()) { alert in
        seen = true
        let delete = alert.buttons[0], cancel = alert.buttons[1]
        check(delete.keyEquivalent == "", "Delete has no key: Return cannot press it")
        check(cancel.keyEquivalent == "\r", "Cancel has Return")
        // Escape goes to a button of its own that presses Cancel.
        let escapes = (alert.window.contentView?.subviews ?? []).compactMap { $0 as? NSButton }.filter { $0.keyEquivalent == "\u{1b}" }
        check(escapes.count == 1 && escapes[0].target === cancel && escapes[0].action == #selector(NSButton.performClick(_:)),
              "Escape presses Cancel")
        check(alert.buttons.filter { $0.keyEquivalent == "\u{1b}" }.isEmpty, "no visible button claims Escape")
        check(delete.hasDestructiveAction, "Delete is marked destructive")
        check(alert.window.initialFirstResponder === cancel, "focus starts on Cancel")
        check(alert.window.firstResponder === cancel, "first responder is Cancel (the space bar presses it)")
        check(alert.window.defaultButtonCell == nil || alert.window.defaultButtonCell !== delete.cell, "Delete is not the default button")
        // Return never presses Delete; it presses Cancel.
        if let ret = key("\r", code: 36) {
            check(!delete.performKeyEquivalent(with: ret), "Return does not press Delete")
            check(cancel.keyEquivalent == "\r" && cancel.isEnabled, "Return reaches Cancel")
        }
        return .alertSecondButtonReturn
    }
    check(seen && !answer, "Cancel answers false")
    check(!DestructiveAsk.isOpen, "the guard is released after the answer")

    // Only the first button deletes.
    check(DestructiveAsk.confirm(makeAlert()) { _ in .alertFirstButtonReturn }, "Delete answers true")
    check(!DestructiveAsk.confirm(makeAlert()) { _ in .abort }, "anything else answers false")

    // A second question while the first is open is refused and never runs.
    var inner: Bool?
    var innerRan = false
    let outer = DestructiveAsk.confirm(makeAlert()) { _ in
        inner = DestructiveAsk.confirm(makeAlert()) { _ in innerRan = true; return .alertFirstButtonReturn }
        return .alertSecondButtonReturn
    }
    check(inner == false && !innerRan, "a second question while one is open is refused, even if it would say yes")
    check(!outer, "the first question keeps its own answer")
    check(DestructiveAsk.confirm(makeAlert()) { _ in .alertFirstButtonReturn }, "a new question works after that")
}

if failures > 0 { print("\(failures) failed"); exit(1) }
print("alert keys tests passed")
