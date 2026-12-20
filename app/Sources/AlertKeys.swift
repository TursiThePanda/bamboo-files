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
