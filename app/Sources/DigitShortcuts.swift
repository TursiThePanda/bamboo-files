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
        // Only the menu bar's own menus: a popup menu (the toolbar's, a Settings picker) can hold
        // items with the same titles and must not get a shortcut.
        guard let menu = note.object as? NSMenu, let main = NSApp.mainMenu else { return }
        var top = menu
        while let up = top.supermenu, up !== main { top = up }
        guard top === main || top.supermenu === main else { return }
        fix(main)
    }

    /// The menu items to pin, by their (localised) title.
    private var pinned: [(title: String, digit: String)] {
        [(ViewMode.icons.title, "1"), (ViewMode.details.title, "2")]
    }

    /// Looks only at the direct items of the menu-bar submenu that holds both view items, i.e. the View menu.
    private func fix(_ main: NSMenu) {
        for top in main.items {
            guard let sub = top.submenu,
                  pinned.allSatisfy({ pin in sub.items.contains { $0.title == pin.title } }) else { continue }
            for item in sub.items {
                guard let pin = pinned.first(where: { $0.title == item.title }),
                      item.keyEquivalent != pin.digit || item.keyEquivalentModifierMask != .command else { continue }
                item.keyEquivalent = pin.digit
                item.keyEquivalentModifierMask = .command
            }
        }
    }
}
