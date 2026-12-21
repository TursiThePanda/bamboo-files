import AppKit

// Run with scripts/test.sh. Compiled together with app/Sources/EscapeUp.swift only.
// Opens real windows wired like a space map window (EscapeUp on the window), sends them the
// Escape key through NSApp.sendEvent at different focus, and prints what happened.

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

@MainActor func escape(to window: NSWindow, flags: NSEvent.ModifierFlags = []) {
    guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                       windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                                       charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) else { return }
    NSApp.sendEvent(event)
}

@MainActor final class Map {
    let window: NSWindow
    let field = NSTextField(string: "query")
    let table = NSTableView()
    let label = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 30))
    var ups = 0
    var guardToken: EscapeUp?

    init(x: CGFloat) {
        window = NSWindow(contentRect: NSRect(x: x, y: 100, width: 400, height: 300), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        field.frame = NSRect(x: 0, y: 250, width: 200, height: 24)
        table.addTableColumn(NSTableColumn(identifier: .init("c")))
        label.isEditable = false; label.isSelectable = true; label.string = "/work/map/photos"
        label.frame = NSRect(x: 0, y: 200, width: 200, height: 30)
        table.frame = NSRect(x: 0, y: 0, width: 200, height: 150)
        for v in [field, table, label] as [NSView] { box.addSubview(v) }
        window.contentView = box
        window.makeKeyAndOrderFront(nil)
        guardToken = EscapeUp(window: window) { [unowned self] in ups += 1 }
    }
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    let a = Map(x: 100), b = Map(x: 600)

    // The rule itself, which needs no window server.
    let esc = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                               characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
    let cmdEsc = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
                                  characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
    let other = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                                 characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!
    a.window.makeFirstResponder(nil)
    check(EscapeUp.takes(esc, in: a.window), "rule: nothing focused")
    a.window.makeFirstResponder(a.table)
    check(EscapeUp.takes(esc, in: a.window), "rule: list focused")
    a.window.makeFirstResponder(a.label)
    check(EscapeUp.takes(esc, in: a.window), "rule: selectable text focused")
    a.window.makeFirstResponder(a.field)
    check(!EscapeUp.takes(esc, in: a.window), "rule: editing a text field is left alone")
    a.window.makeFirstResponder(a.table)
    check(!EscapeUp.takes(cmdEsc, in: a.window), "rule: ⌘Esc is not ours")
    check(!EscapeUp.takes(other, in: a.window), "rule: other keys are not ours")

    // Dispatching real key events needs windows with numbers, so a window server (a logged-in Mac).
    guard a.window.windowNumber > 0 else {
        print(failures == 0 ? "SKIPPED the dispatch checks: no window server here; run on the Mac" : "\(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }

    // Focus on each kind of view: Escape goes up once every time.
    a.window.makeFirstResponder(nil)
    escape(to: a.window)
    check(a.ups == 1, "nothing focused: Esc goes up")
    a.window.makeFirstResponder(a.table)
    escape(to: a.window)
    check(a.ups == 2, "list focused: Esc goes up")
    a.window.makeFirstResponder(a.label)
    escape(to: a.window)
    check(a.ups == 3, "selectable text below focused: Esc goes up")

    // A text field being edited keeps its own Escape.
    a.window.makeFirstResponder(a.field)
    check(a.window.firstResponder is NSTextView, "field editor is active")
    escape(to: a.window)
    check(a.ups == 3, "editing a text field: Esc is left to the field")

    // Keys with modifiers are not ours.
    a.window.makeFirstResponder(a.table)
    escape(to: a.window, flags: .command)
    check(a.ups == 3, "⌘Esc is not ours")

    // Two windows: only the one the key is for.
    b.window.makeFirstResponder(b.table)
    escape(to: b.window)
    check(b.ups == 1 && a.ups == 3, "second window: only that window goes up")
    escape(to: a.window)
    check(a.ups == 4 && b.ups == 1, "first window again: only that window goes up")

    // A sheet keeps its Escape.
    let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
    sheet.isReleasedWhenClosed = false
    a.window.beginSheet(sheet)
    check(a.window.attachedSheet != nil, "sheet is open")
    escape(to: a.window)
    check(a.ups == 4, "sheet open: Esc is left alone")
    a.window.endSheet(sheet)

    // The monitor goes with the window.
    a.window.close()
    check(a.guardToken != nil, "token still held")
    escape(to: a.window)
    check(a.ups == 4, "closed window: no monitor")
    escape(to: b.window)
    check(b.ups == 2, "other window still works after the first closed")
    b.window.close()

    print(failures == 0 ? "all passed" : "\(failures) failed")
    exit(failures == 0 ? 0 : 1)
}
