// BAM-56: drives a built Bamboo through the Accessibility API (AXUIElement) and checks what the
// accessibility tree says. No LLM, no pixel matching. Started by scripts/ui-test.sh, which makes
// the app and a folder of test files. Usage: ui-test <app> <test folder> <failure folder> <pid file>
// (the pid file gets the process id of the copy this runner starts, so the script can stop just that one)
// Scenario 1: open the folder, select a file, press ⌘I, and the inspector (preview pane, BAM-49) shows it.
import AppKit
import ApplicationServices

setvbuf(stdout, nil, _IOLBF, 0)

func die(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

// Arguments first, so a wrong call fails with 2 before anything else is looked at.
guard CommandLine.arguments.count == 5 else {
    die("usage: ui-test <app> <test folder> <failure folder> <pid file>", code: 2)
}

// The permission belongs to the program that runs this one (Terminal, iTerm, ...), or to this
// binary when it is started on its own. Without it every AX call fails without saying why.
// No system prompt: the text below says what to allow.
guard AXIsProcessTrusted() else {
    die("""
    ui-test: no Accessibility permission, nothing was clicked.
    Allow it in System Settings > Privacy & Security > Accessibility for the program that runs this
    test (Terminal, iTerm, ...), or for this binary: \(CommandLine.arguments[0])
    Then run scripts/ui-test.sh again.
    """, code: 77)
}
let appURL = URL(fileURLWithPath: CommandLine.arguments[1])
let folder = URL(fileURLWithPath: CommandLine.arguments[2])
let failures = URL(fileURLWithPath: CommandLine.arguments[3])
let fileName = "alpha.txt"

// MARK: AX helpers

func attr(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, name as CFString, &value) == .success ? value : nil
}
func children(_ e: AXUIElement) -> [AXUIElement] { (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }
func text(_ e: AXUIElement, _ name: String) -> String { (attr(e, name) as? String) ?? "" }
func windows(_ app: AXUIElement) -> [AXUIElement] { (attr(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [] }

/// The strings an element shows: its value, title and description (SwiftUI and AppKit use different ones).
func labels(_ e: AXUIElement) -> [String] {
    [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute].map { text(e, $0) }.filter { !$0.isEmpty }
}

/// Depth-first search for the first element at or below `root` that `match` accepts.
func find(_ root: AXUIElement, depth: Int = 12, _ match: (AXUIElement) -> Bool) -> AXUIElement? {
    if match(root) { return root }
    guard depth > 0 else { return nil }
    for child in children(root) { if let hit = find(child, depth: depth - 1, match) { return hit } }
    return nil
}

var appPID: pid_t = 0

func dump(_ e: AXUIElement, _ indent: String = "", depth: Int = 7) {
    print("\(indent)\(text(e, kAXRoleAttribute)) \(labels(e))")
    guard depth > 0 else { return }
    for c in children(e) { dump(c, indent + "  ", depth: depth - 1) }
}

/// A failure: say what, keep a screenshot and the windows' trees, quit the app, exit 1.
func fail(_ message: String) -> Never {
    print("FAIL: \(message)")
    try? FileManager.default.createDirectory(at: failures, withIntermediateDirectories: true)
    let path = failures.appendingPathComponent("scenario1.png").path
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    p.arguments = ["-x", path]
    if (try? p.run()) != nil { p.waitUntilExit(); print("screenshot: \(path)") }
    if appPID != 0 { for w in windows(AXUIElementCreateApplication(appPID)) { dump(w) } }
    NSRunningApplication(processIdentifier: appPID)?.terminate()
    exit(1)
}

func waitFor<T>(_ what: String, seconds: Double = 15, _ probe: () -> T?) -> T {
    let end = Date().addingTimeInterval(seconds)
    repeat {
        if let hit = probe() { return hit }
        Thread.sleep(forTimeInterval: 0.2)
    } while Date() < end
    fail("timed out waiting for: \(what)")
}

func key(_ code: CGKeyCode, command: Bool) {
    for down in [true, false] {
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else { continue }
        if command { event.flags = .maskCommand }
        event.postToPid(appPID)
    }
}

// MARK: Scenario 1

print("1. open the folder, select \(fileName), ⌘I shows the inspector")
// A fresh process, in English whatever the system language, so window titles can be compared.
let config = NSWorkspace.OpenConfiguration()
config.createsNewApplicationInstance = true
config.activates = true
config.arguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-ApplePersistenceIgnoreState", "YES"]
var launched: NSRunningApplication?
var launchError: Error?
var opened = false
NSWorkspace.shared.open([folder], withApplicationAt: appURL, configuration: config) { app, error in
    launched = app; launchError = error; opened = true
}
// The completion handler runs on the main queue: keep it turning.
while !opened { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
guard let app = launched else { die("could not start \(appURL.path): \(launchError.map { "\($0)" } ?? "unknown")") }
appPID = app.processIdentifier
do {
    try "\(appPID)".write(toFile: CommandLine.arguments[4], atomically: true, encoding: .utf8)
} catch {
    app.forceTerminate()
    die("could not write the pid file \(CommandLine.arguments[4]): \(error)")
}
let axApp = AXUIElementCreateApplication(appPID)

/// The item for `fileName`: a list row (AXRow) with the name inside, else any element that carries
/// the name and is not static text (the icon view shows items as role-less AXUnknown elements).
func findItem() -> AXUIElement? {
    for window in windows(axApp) {
        if let hit = find(window, { text($0, kAXRoleAttribute) == kAXRowRole && find($0, { labels($0).contains(fileName) }) != nil }) { return hit }
    }
    for window in windows(axApp) {
        if let hit = find(window, { text($0, kAXRoleAttribute) != kAXStaticTextRole && labels($0).contains(fileName) }) { return hit }
    }
    return nil
}
let row: AXUIElement = waitFor("an item for \(fileName) in the folder window", findItem)
print("   found the item (\(text(row, kAXRoleAttribute)))")

func isSelected() -> Bool { (attr(row, kAXSelectedAttribute) as? Bool) == true }
if AXUIElementSetAttributeValue(row, kAXSelectedAttribute as CFString, kCFBooleanTrue) != .success || !isSelected() {
    // Not selectable through AX (icon view): click its middle.
    guard let posRef = attr(row, kAXPositionAttribute), let sizeRef = attr(row, kAXSizeAttribute) else {
        fail("the item for \(fileName) cannot be selected through AXSelected and has no position to click")
    }
    var pos = CGPoint.zero, size = CGSize.zero
    AXValueGetValue(posRef as! AXValue, .cgPoint, &pos)
    AXValueGetValue(sizeRef as! AXValue, .cgSize, &size)
    let point = CGPoint(x: pos.x + size.width / 2, y: pos.y + size.height / 2)
    NSRunningApplication(processIdentifier: appPID)?.activate()
    Thread.sleep(forTimeInterval: 0.5)
    for type in [CGEventType.leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
    }
    print("   clicked at \(Int(point.x)),\(Int(point.y))")
}
_ = waitFor("the item to report itself selected") { isSelected() ? true : nil }
print("   selected")

/// Is the inspector of `fileName` in a window: a General section, and a heading with the name
/// (the list row has the name too, but a row is not static text).
func inspectorShown() -> Bool {
    windows(axApp).contains { window in
        find(window, { labels($0).contains("General") }) != nil
            && find(window, { text($0, kAXRoleAttribute) == kAXStaticTextRole && labels($0).contains(fileName) }) != nil
    }
}
// The script starts with the preview pane off; if the inspector is there already, ⌘I proves nothing.
if inspectorShown() { fail("the inspector is shown before ⌘I (preview pane not off at the start)") }

app.activate()
Thread.sleep(forTimeInterval: 0.5)
key(34, command: true)   // ⌘I

_ = waitFor("the inspector for \(fileName) (\"General\" and \"Where\") after ⌘I") {
    inspectorShown() && windows(axApp).contains { find($0, { labels($0).contains("Where") }) != nil } ? true : nil
}
print("   the inspector shows \(fileName) with its General section")

// Leave nothing behind: quit the app (the script also stops it by pid).
app.terminate()
print("PASS")
exit(0)
