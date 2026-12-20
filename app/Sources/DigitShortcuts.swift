import AppKit

/// Keeps ⌘1 and ⌘2 of the View menu as the digits, the way Finder's are.
///
/// SwiftUI turns `.keyboardShortcut("2")` into the character the current layout types on that key,
/// so on a Czech keyboard the menu showed ⌘ě and Icons (⌘1, where the layout types "+") showed
/// nothing. An NSMenuItem whose key equivalent is a plain digit is matched by AppKit against the
/// number-row key itself, whatever the layout, and shows as ⌘1. Checked on macOS 27 with the
/// Czech layout: an item "1" fires on ⌘ + the key that types "+", an item "2" on ⌘ + the key
/// that types "ě" (not checked on macOS 13).
@MainActor
final class DigitShortcuts: NSObject {
    static let shared = DigitShortcuts()
    private override init() {}
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        let center = NotificationCenter.default
        for name in [NSMenu.didAddItemNotification, NSMenu.didChangeItemNotification] {
            center.addObserver(self, selector: #selector(menuChanged(_:)), name: name, object: nil)
        }
        if let main = NSApp.mainMenu { fix(main) }
    }

    @objc private func menuChanged(_ note: Notification) {
        if let menu = note.object as? NSMenu { fix(menu) }
    }

    /// The menu items to pin, by their (localised) title.
    private var pinned: [(title: String, digit: String)] {
        [(ViewMode.icons.title, "1"), (ViewMode.details.title, "2")]
    }

    private func fix(_ menu: NSMenu) {
        for item in menu.items {
            if let sub = item.submenu, sub !== menu { fix(sub) }
            guard item.keyEquivalentModifierMask == .command,
                  let pin = pinned.first(where: { $0.title == item.title }),
                  item.keyEquivalent != pin.digit else { continue }
            item.keyEquivalent = pin.digit
        }
    }
}
