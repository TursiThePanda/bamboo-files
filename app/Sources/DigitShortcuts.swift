import SwiftUI
import Carbon

/// Keeps ⌘0 to ⌘4 of the menus as the digits, the way Finder's are, on every keyboard layout.
///
/// `.keyboardShortcut("2")` becomes the character the current layout types on that key: on a Czech
/// keyboard the menu showed ⌘ě. `localization: .custom` leaves the digit in the menu. AppKit then no
/// longer finds it by the key of the number row, so ⌘ with that key is turned into the digit before
/// the windows and the menus see it.
///
/// Never set `keyEquivalent` of a menu item from a menu notification. AppKit posts
/// `NSMenu.didChangeItemNotification` while it holds the lock of its key equivalents, and setting one
/// takes the same lock: the app stood still for good (0.9.2 to 0.9.4, found 2026-12-25).
@MainActor
final class DigitShortcuts: ObservableObject {
    static let shared = DigitShortcuts()
    private var monitor: Any?
    private var observer: NSObjectProtocol?

    /// The "+" of ⌘+ (Bigger Icons, Zoom In). On layouts that type "+" on a digit key (Czech, Slovak) that
    /// key is ⌘1 already, so there the key is "=", which such layouts type without Shift (#17).
    @Published private(set) var plus = "+"

    private init() { layoutChanged() }

    static let zero = KeyboardShortcut("0", modifiers: .command, localization: .custom)
    static let one = KeyboardShortcut("1", modifiers: .command, localization: .custom)
    static let two = KeyboardShortcut("2", modifiers: .command, localization: .custom)
    static let three = KeyboardShortcut("3", modifiers: .command, localization: .custom)
    static let four = KeyboardShortcut("4", modifiers: .command, localization: .custom)
    /// Read in a view that observes `shared`, so the menu follows a change of the layout.
    var bigger: KeyboardShortcut {
        plus == "+" ? KeyboardShortcut("+", modifiers: .command) : KeyboardShortcut("=", modifiers: .command, localization: .custom)
    }

    func start() {
        guard monitor == nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { DigitShortcuts.shared.layoutChanged() }
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let plus = MainActor.assumeIsolated { DigitShortcuts.shared.plus }
            let event = DigitShortcuts.translated(event, plus: plus)
            return MainActor.assumeIsolated { DigitShortcuts.changeView(event) } ? nil : event
        }
    }

    /// ⌘1 to ⌘4 in a browser window, done here and only shown in the View menu. The ticked items of the
    /// menu bar keep the state they were made with until the menu is opened: after a start the keys did
    /// nothing, and with two panes they changed the pane that was active before.
    private static func changeView(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
              let window = event.window, window.attachedSheet == nil,
              let tab = NavigationGestures.windowModel(for: window)?.activeTab else { return false }
        let mode: ViewMode
        switch event.charactersIgnoringModifiers {
        case "1": mode = .icons
        case "2": mode = .details
        case "3": mode = .columns
        case "4": mode = .list
        default: return false
        }
        // Dimmed in the menu where there is no path to show.
        guard mode != .columns || tab.canShowColumns else { return false }
        tab.setViewMode(mode)
        return true
    }

    private func layoutChanged() {
        let now = Self.typesPlusOnDigitKey() ? "=" : "+"
        if now != plus { plus = now }
    }

    /// ⌘ with a key from 0 to 4 of the number row as ⌘0 to ⌘4, and ⌘ with the "+" of the numeric keypad as
    /// the key of Bigger Icons and Zoom In. Every other event as it came.
    nonisolated static func translated(_ event: NSEvent, plus: String) -> NSEvent {
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command else { return event }
        let key: String
        switch Int(event.keyCode) {
        case kVK_ANSI_0: key = "0"
        case kVK_ANSI_1: key = "1"
        case kVK_ANSI_2: key = "2"
        case kVK_ANSI_3: key = "3"
        case kVK_ANSI_4: key = "4"
        case kVK_ANSI_KeypadPlus: key = plus
        default: return event
        }
        guard event.charactersIgnoringModifiers != key else { return event }
        return NSEvent.keyEvent(with: event.type, location: event.locationInWindow, modifierFlags: event.modifierFlags,
                                timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil,
                                characters: key, charactersIgnoringModifiers: key, isARepeat: event.isARepeat,
                                keyCode: event.keyCode) ?? event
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
}
