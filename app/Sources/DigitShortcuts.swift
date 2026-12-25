import AppKit
import Carbon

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
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(layoutChanged),
            name: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil)
        layoutChanged()
        // The "+" of the numeric keypad stays in use beside "=".
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == UInt16(kVK_ANSI_KeypadPlus),
                  event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command else { return event }
            return MainActor.assumeIsolated { self?.pressPlus() ?? false } ? nil : event
        }
    }

    private func pressPlus() -> Bool {
        guard plus != "+" else { return false }
        for sub in NSApp.mainMenu?.items.compactMap(\.submenu) ?? [] {
            sub.update()
            if let i = sub.items.firstIndex(where: { $0.keyEquivalent == plus && $0.keyEquivalentModifierMask == .command && $0.isEnabled }) {
                sub.performActionForItem(at: i)
                return true
            }
        }
        return false
    }

    /// The "+" of ⌘+ (Bigger Icons, Zoom In). On layouts that type "+" on a digit key (Czech, Slovak) that
    /// key is ⌘1 already, so there the key is "=", which such layouts type without Shift (#17).
    private(set) var plus = "+"

    @objc private func layoutChanged() {
        plus = Self.typesPlusOnDigitKey() ? "=" : "+"
        if let main = NSApp.mainMenu { fix(main) }
    }

    /// Whether the keyboard layout in use types "+" on a key of the number row, without Shift.
    static func typesPlusOnDigitKey(_ source: TISInputSource? = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()) -> Bool {
        guard let source, let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return false }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes -> Bool in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return false }
            return [18, 19, 20, 21, 23, 22, 26, 28, 25, 29].contains { (key: UInt16) in
                var dead: UInt32 = 0, length = 0, text = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(layout, key, UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                                            OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &length, &text)
                return status == noErr && length == 1 && text[0] == 0x2B
            }
        }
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

    /// The menu items to pin, by their (localised) title: those of the View menu and of the Picture menu.
    private var pinned: [[(title: String, key: String)]] {
        [[(ViewMode.icons.title, "1"), (ViewMode.details.title, "2"), (String(localized: "Bigger Icons"), plus)],
         [(String(localized: "Actual Size"), "1"), (String(localized: "Zoom In"), plus)]]
    }

    /// Looks only at the direct items of the menu-bar submenu that holds all items of a group.
    func fix(_ main: NSMenu) {
        for group in pinned {
            for top in main.items {
                guard let sub = top.submenu,
                      group.allSatisfy({ pin in sub.items.contains { $0.title == pin.title } }) else { continue }
                for item in sub.items {
                    guard let pin = group.first(where: { $0.title == item.title }),
                          item.keyEquivalent != pin.key || item.keyEquivalentModifierMask != .command else { continue }
                    item.keyEquivalent = pin.key
                    item.keyEquivalentModifierMask = .command
                }
            }
        }
    }
}
