// BAM-56, BAM-107: drives a built Bamboo through the Accessibility API (AXUIElement) and checks what
// the accessibility tree says and what is on the disk. No LLM, no pixel matching. Started by
// scripts/ui-test.sh, which makes the app and an empty folder for the run.
// Usage: ui-test <app> <test folder> <failure folder> <pid file> [scenario ...]
// (the pid file gets the process id of the copy a scenario starts, so the script can stop just that one)
// Scenarios, each in its own subfolder and its own fresh copy of the app, independent of the others:
//   inspector      open the folder, select a file, ⌘I shows the inspector (preview pane, BAM-49)
//   rename         select a file, File > Rename, type a new name, Return: the disk and the window follow
//   copy-conflict  two panes, Copy to Other Pane over a file with other content, Keep Both: both stay
//   context-menu   open the context menu of a file through AXShowMenu, check its items, Esc; run nothing
// A failed scenario keeps a screenshot and a dump of the windows, and the next one still runs.
// Exit: 0 all passed, 1 some failed, 2 wrong call, 77 no Accessibility permission.
import AppKit
import ApplicationServices

setvbuf(stdout, nil, _IOLBF, 0)

func die(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

let scenarioNames = ["inspector", "rename", "copy-conflict", "context-menu"]

// Arguments first, so a wrong call fails with 2 before anything else is looked at.
guard CommandLine.arguments.count >= 5 else {
    die("usage: ui-test <app> <test folder> <failure folder> <pid file> [\(scenarioNames.joined(separator: "|")) ...]", code: 2)
}
let requested = Array(CommandLine.arguments.dropFirst(5))
if let bad = requested.first(where: { !scenarioNames.contains($0) }) {
    die("ui-test: no scenario \"\(bad)\"; there are: \(scenarioNames.joined(separator: ", "))", code: 2)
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
let root = URL(fileURLWithPath: CommandLine.arguments[2])
let failures = URL(fileURLWithPath: CommandLine.arguments[3])
let pidFile = CommandLine.arguments[4]
let fm = FileManager.default

/// A scenario that did not go as expected: what was expected and what was seen.
struct Failure: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

// MARK: AX helpers

func attr(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, name as CFString, &value) == .success ? value : nil
}
/// An attribute that holds an element (the menu bar, the focused element).
func element(_ e: AXUIElement, _ name: String) -> AXUIElement? {
    guard let value = attr(e, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    return unsafeBitCast(value, to: AXUIElement.self)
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

func center(of e: AXUIElement) -> CGPoint? {
    guard let posRef = attr(e, kAXPositionAttribute), let sizeRef = attr(e, kAXSizeAttribute),
          CFGetTypeID(posRef) == AXValueGetTypeID(), CFGetTypeID(sizeRef) == AXValueGetTypeID() else { return nil }
    var pos = CGPoint.zero, size = CGSize.zero
    AXValueGetValue(unsafeBitCast(posRef, to: AXValue.self), .cgPoint, &pos)
    AXValueGetValue(unsafeBitCast(sizeRef, to: AXValue.self), .cgSize, &size)
    return CGPoint(x: pos.x + size.width / 2, y: pos.y + size.height / 2)
}

/// The element and everything below it as indented text.
func dump(_ e: AXUIElement, _ indent: String = "", depth: Int = 8) -> String {
    var out = "\(indent)\(text(e, kAXRoleAttribute)) \(labels(e))\n"
    guard depth > 0 else { return out }
    for c in children(e) { out += dump(c, indent + "  ", depth: depth - 1) }
    return out
}

// MARK: The app under test

var app: NSRunningApplication?
var appPID: pid_t = 0
var axApp = AXUIElementCreateApplication(getpid())   // replaced by launch()

/// Windows, sheets and open pop-up menus of the app: everything but the menu bar.
func appContent() -> [AXUIElement] { children(axApp).filter { text($0, kAXRoleAttribute) != kAXMenuBarRole } }

/// Waits by running the main run loop, so AppKit state (front app, running apps) keeps updating.
func pause(_ seconds: Double) {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        RunLoop.current.run(until: end)   // may return at once when it has no source: sleep the rest
        if Date() < end { Thread.sleep(forTimeInterval: min(0.01, end.timeIntervalSinceNow)) }
    }
}

func waitFor<T>(_ what: String, seconds: Double = 15, _ probe: () -> T?) throws -> T {
    let end = Date().addingTimeInterval(seconds)
    repeat {
        if let hit = probe() { return hit }
        pause(0.2)
    } while Date() < end
    throw Failure("timed out waiting for: \(what)")
}

/// Waits until `probe` is true, for conditions that are not an element.
func waitUntil(_ what: String, seconds: Double = 15, _ probe: () -> Bool) throws {
    _ = try waitFor(what, seconds: seconds) { probe() ? true : nil }
}

/// The Dev app must be in front before a key or a click, or they go to some other program.
func ensureFront(_ before: String) throws {
    guard let app else { throw Failure("the app is not running before \(before)") }
    if NSWorkspace.shared.frontmostApplication?.processIdentifier != appPID { app.activate() }   // activating again could close an open menu
    pause(0.05)
    let end = Date().addingTimeInterval(3)
    while NSWorkspace.shared.frontmostApplication?.processIdentifier != appPID {
        if Date() > end {
            let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "nothing"
            throw Failure("the Dev app is not in front before \(before) (in front: \(front)); nothing was pressed")
        }
        pause(0.1)
    }
}

func key(_ code: CGKeyCode, command: Bool = false, before: String) throws {
    try ensureFront(before)
    for down in [true, false] {
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else { continue }
        if command { event.flags = .maskCommand }
        event.postToPid(appPID)
    }
}

func click(_ point: CGPoint, right: Bool = false, before: String) throws {
    try ensureFront(before)
    let types: [CGEventType] = right ? [.rightMouseDown, .rightMouseUp] : [.leftMouseDown, .leftMouseUp]
    for type in types {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: right ? .right : .left)?.post(tap: .cghidEventTap)
    }
}

// MARK: Menu bar

/// The item with this title in the menu bar's menus, and the menu bar item (File, View, Go, ...) it is under.
func menuBarItem(_ title: String) -> (item: AXUIElement, top: AXUIElement)? {
    guard let bar = element(axApp, kAXMenuBarAttribute) else { return nil }
    for top in children(bar) {
        if let hit = find(top, depth: 4, { text($0, kAXRoleAttribute) == kAXMenuItemRole && text($0, kAXTitleAttribute) == title }) {
            return (hit, top)
        }
    }
    return nil
}

/// Presses a menu item through its AXPress action: no key, so the app need not be in front. A
/// SwiftUI menu may only know whether an item is enabled once it has been opened, so when the item
/// stays dimmed the menu is opened (its title in the bar pressed) and looked at again.
func pressMenu(_ title: String) throws {
    let found = try waitFor("the menu item \"\(title)\" in the menu bar") { menuBarItem(title) }
    func enabled() -> Bool { (attr(found.item, kAXEnabledAttribute) as? Bool) == true }
    if (try? waitFor("", seconds: 2, { enabled() ? true : nil })) == nil {
        _ = AXUIElementPerformAction(found.top, kAXPressAction as CFString)
        try waitUntil("the menu item \"\(title)\" to be enabled", seconds: 5, enabled)
    }
    // An item that opens a dialog or a menu stops the app's run loop, so the call may report
    // kAXErrorCannotComplete although it was done; the check that follows decides.
    let result = AXUIElementPerformAction(found.item, kAXPressAction as CFString)
    guard result == .success || result == .cannotComplete else {
        throw Failure("AXPress on the menu item \"\(title)\" was refused (\(result.rawValue))")
    }
}

// MARK: Files and rows

func write(_ content: String, to url: URL) throws {
    try content.write(to: url, atomically: true, encoding: .utf8)
}
func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
func names(in folder: URL) -> [String] {
    ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
}

/// The list rows (AXRow) of the windows with `name` inside, the left-most first (two panes).
func rows(named name: String) -> [AXUIElement] {
    var hits: [AXUIElement] = []
    func walk(_ e: AXUIElement, _ depth: Int) {
        if text(e, kAXRoleAttribute) == kAXRowRole {
            if find(e, { labels($0).contains(name) }) != nil { hits.append(e) }
            return
        }
        guard depth > 0 else { return }
        for c in children(e) { walk(c, depth - 1) }
    }
    for window in windows(axApp) { walk(window, 12) }
    return hits.sorted { (center(of: $0)?.x ?? 0) < (center(of: $1)?.x ?? 0) }
}

/// The item for `name`: a list row with the name inside, else any element that carries the name and
/// is not static text (the icon view shows items as role-less AXUnknown elements).
func fileRow(_ name: String) throws -> AXUIElement {
    try waitFor("an item for \(name) in the folder window") {
        if let row = rows(named: name).first { return row }
        for window in windows(axApp) {
            if let hit = find(window, { text($0, kAXRoleAttribute) != kAXStaticTextRole && labels($0).contains(name) }) { return hit }
        }
        return nil
    }
}

func isSelected(_ row: AXUIElement) -> Bool { (attr(row, kAXSelectedAttribute) as? Bool) == true }

/// Selects an item through AXSelected, else (the icon view) with a click in its middle.
func select(_ row: AXUIElement, _ what: String) throws {
    if AXUIElementSetAttributeValue(row, kAXSelectedAttribute as CFString, kCFBooleanTrue) != .success || !isSelected(row) {
        guard let point = center(of: row) else { throw Failure("\(what) cannot be selected through AXSelected and has no position to click") }
        try click(point, before: "clicking \(what)")
        print("   clicked \(what) at \(Int(point.x)),\(Int(point.y))")
    }
    try waitUntil("\(what) to report itself selected") { isSelected(row) }
}

// MARK: Starting and stopping the app

/// Known state for a scenario, in the Dev app's own preferences only (never the installed Bamboo's).
func resetPreferences() throws {
    guard let id = Bundle(url: appURL)?.bundleIdentifier, id.hasSuffix(".dev") else {
        throw Failure("\(appURL.path) has no bundle id ending in .dev: refusing to touch its preferences")
    }
    func defaults(_ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        p.arguments = args
        p.standardError = FileHandle.nullDevice
        if (try? p.run()) != nil { p.waitUntilExit() }
    }
    defaults(["write", id, "showPreview", "-bool", "NO"])
    defaults(["delete", id, "inspectorFolded"])
    defaults(["write", id, "defaultViewMode", "-string", "details"])   // the list view; a new folder has no view of its own
    defaults(["write", id, "dualPane", "-bool", "NO"])   // kept between launches: a scenario with Two Panes would leave them on
    defaults(["delete", id, "paneRatio"])
    defaults(["delete", id, "windowStates"])   // else the windows of the last scenario come back
}

/// A fresh process, in English whatever the system language, so window titles can be compared.
func launch(opening folder: URL) throws {
    try resetPreferences()
    let config = NSWorkspace.OpenConfiguration()
    config.createsNewApplicationInstance = true
    config.activates = true
    config.arguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-ApplePersistenceIgnoreState", "YES"]
    var launched: NSRunningApplication?
    var launchError: Error?
    var opened = false
    NSWorkspace.shared.open([folder], withApplicationAt: appURL, configuration: config) { a, error in
        launched = a; launchError = error; opened = true
    }
    // The completion handler runs on the main queue: keep it turning.
    while !opened { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
    guard let started = launched else { throw Failure("could not start \(appURL.path): \(launchError.map { "\($0)" } ?? "unknown")") }
    app = started
    appPID = started.processIdentifier
    axApp = AXUIElementCreateApplication(appPID)
    do { try "\(appPID)".write(toFile: pidFile, atomically: true, encoding: .utf8) } catch {
        throw Failure("could not write the pid file \(pidFile): \(error)")
    }
}

/// Quits the copy this scenario started (this process, by its NSRunningApplication) and waits for it.
func quit() {
    guard let started = app else { return }
    func waitGone(_ seconds: Double) {
        let end = Date().addingTimeInterval(seconds)
        while !started.isTerminated && Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
    }
    if !started.isTerminated { started.terminate(); waitGone(8) }
    if !started.isTerminated { started.forceTerminate(); waitGone(3) }
    app = nil
    appPID = 0
}

/// A failure: a screenshot and a dump of the windows, each in its own file named after the scenario.
func keepEvidence(_ scenario: String) {
    try? fm.createDirectory(at: failures, withIntermediateDirectories: true)
    let png = failures.appendingPathComponent("\(scenario).png").path
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
    p.arguments = ["-x", png]
    if (try? p.run()) != nil { p.waitUntilExit(); print("   screenshot: \(png)") }
    guard app != nil else { return }
    let tree = appContent().map { dump($0) }.joined()
    let txt = failures.appendingPathComponent("\(scenario).txt")
    try? tree.write(to: txt, atomically: true, encoding: .utf8)
    print("   window dump: \(txt.path)")
    print(tree.split(separator: "\n").map { "   | " + $0 }.joined(separator: "\n"))
}

// MARK: Scenario: inspector

func inspector(_ dir: URL) throws {
    let name = "alpha.txt"
    try write("hello", to: dir.appendingPathComponent(name))
    try write("hello", to: dir.appendingPathComponent("beta.txt"))
    try fm.createDirectory(at: dir.appendingPathComponent("gamma"), withIntermediateDirectories: true)
    try launch(opening: dir)
    let row = try fileRow(name)
    print("   found the item (\(text(row, kAXRoleAttribute)))")
    try select(row, name)
    print("   selected")

    /// Is the inspector of the file in a window: a General section, and a heading with the name
    /// (the list row has the name too, but a row is not static text).
    func inspectorShown() -> Bool {
        windows(axApp).contains { window in
            find(window, { labels($0).contains("General") }) != nil
                && find(window, { text($0, kAXRoleAttribute) == kAXStaticTextRole && labels($0).contains(name) }) != nil
        }
    }
    // The scenario starts with the preview pane off; if the inspector is there already, ⌘I proves nothing.
    if inspectorShown() { throw Failure("the inspector is shown before ⌘I (preview pane not off at the start)") }
    pause(0.5)
    try key(34, command: true, before: "⌘I")
    try waitUntil("the inspector for \(name) (\"General\" and \"Where\") after ⌘I") {
        inspectorShown() && windows(axApp).contains { find($0, { labels($0).contains("Where") }) != nil }
    }
    print("   the inspector shows \(name) with its General section")
}

// MARK: Scenario: rename

/// File > Rename (F2) puts the name of the selected item into a text field to type in; Return ends it
/// (DetailsView startRenameWhenReady, controlTextDidEndEditing). Return on the list alone would open the file.
func rename(_ dir: URL) throws {
    let old = "beta.txt", new = "beta-renamed.txt"
    try write("alpha", to: dir.appendingPathComponent("alpha.txt"))
    try write("renaming me", to: dir.appendingPathComponent(old))
    try launch(opening: dir)
    try select(try fileRow(old), old)
    try pressMenu("Rename")
    // The name is editable now: the focused element of the app is the text field with the old name.
    let field: AXUIElement = try waitFor("a focused text field with \"\(old)\" to type the new name in") {
        guard let e = element(axApp, kAXFocusedUIElementAttribute) else { return nil }
        let role = text(e, kAXRoleAttribute)
        return (role == kAXTextFieldRole || role == kAXTextAreaRole) && text(e, kAXValueAttribute) == old ? e : nil
    }
    print("   the name is being edited")
    guard AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, new as CFString) == .success,
          text(field, kAXValueAttribute) == new else {
        throw Failure("the name field would not take the new text through AXValue (it shows \"\(text(field, kAXValueAttribute))\")")
    }
    pause(0.3)
    try key(36, before: "Return to end the rename")
    try waitUntil("\(new) on the disk and \(old) gone") {
        fm.fileExists(atPath: dir.appendingPathComponent(new).path) && !fm.fileExists(atPath: dir.appendingPathComponent(old).path)
    }
    guard read(dir.appendingPathComponent(new)) == "renaming me" else { throw Failure("\(new) has other content than \(old) had") }
    guard names(in: dir) == ["alpha.txt", new] else { throw Failure("the folder holds \(names(in: dir)), expected only alpha.txt and \(new)") }
    print("   on the disk: \(new) with the old content, \(old) gone")
    try waitUntil("a row for \(new) in the window and none for \(old)") { !rows(named: new).isEmpty && rows(named: old).isEmpty }
    print("   in the window: a row for \(new), none for \(old)")
}

// MARK: Scenario: copy with a collision

/// dir/dst/a.txt holds "existing", dir/a.txt "incoming". The app opens dst, Two Panes shows it twice,
/// the left pane goes to the enclosing folder (Go menu), a.txt there is copied to the other pane (the
/// File menu item of F5): no clipboard, no key. The dialog (JobWorker, an NSAlert) offers Keep Both.
func copyConflict(_ dir: URL) throws {
    let dst = dir.appendingPathComponent("dst")
    try fm.createDirectory(at: dst, withIntermediateDirectories: true)
    try write("existing", to: dst.appendingPathComponent("a.txt"))
    try write("incoming", to: dir.appendingPathComponent("a.txt"))
    try launch(opening: dst)
    _ = try fileRow("a.txt")
    try pressMenu("Two Panes")
    try waitUntil("a second pane (two rows for a.txt)") { rows(named: "a.txt").count == 2 }
    try pressMenu("Enclosing Folder")
    try waitUntil("the left pane in the enclosing folder (a row for dst there)") { !rows(named: "dst").isEmpty }
    let panes = rows(named: "a.txt")
    guard panes.count == 2 else { throw Failure("expected a.txt in both panes, found \(panes.count) rows") }
    print("   left pane: the folder with a.txt (incoming), right pane: dst with a.txt (existing)")
    try select(panes[0], "a.txt in the left pane")
    try pressMenu("Copy to Other Pane")

    // The question: an alert saying “a.txt” already exists in dst, with a Keep Both button.
    let keepBoth: AXUIElement = try waitFor("the conflict dialog with a Keep Both button") {
        for top in appContent() {
            if find(top, { text($0, kAXRoleAttribute) == kAXStaticTextRole && labels($0).contains { $0.contains("already exists in") } }) != nil,
               let button = find(top, { text($0, kAXRoleAttribute) == kAXButtonRole && text($0, kAXTitleAttribute) == "Keep Both" }) { return button }
        }
        return nil
    }
    print("   the dialog asks, with Keep Both")
    let pressed = AXUIElementPerformAction(keepBoth, kAXPressAction as CFString)   // the alert closes at once: cannotComplete may mean done
    guard pressed == .success || pressed == .cannotComplete else { throw Failure("AXPress on Keep Both was refused (\(pressed.rawValue))") }

    try waitUntil("two files in dst (a.txt and the kept copy)") { names(in: dst).count == 2 }
    let list = names(in: dst)
    guard read(dst.appendingPathComponent("a.txt")) == "existing" else {
        throw Failure("dst/a.txt lost its content: it holds \(read(dst.appendingPathComponent("a.txt")) ?? "nothing")")
    }
    guard let other = list.first(where: { $0 != "a.txt" }), read(dst.appendingPathComponent(other)) == "incoming" else {
        throw Failure("no second file with the incoming content in dst: \(list)")
    }
    guard read(dir.appendingPathComponent("a.txt")) == "incoming" else { throw Failure("the source a.txt changed") }
    print("   on the disk: dst/a.txt still \"existing\", \(other) holds \"incoming\", the source is untouched")
    try waitUntil("the conflict dialog to be gone") { !appContent().contains { find($0, { text($0, kAXTitleAttribute) == "Keep Both" }) != nil } }
}

// MARK: Scenario: context menu

/// The open pop-up menu of a file (not the menu bar): an AXMenu with the item Rename inside.
func popupMenu() -> AXUIElement? {
    for top in appContent() {
        let hit = find(top, depth: 12) { e in
            text(e, kAXRoleAttribute) == kAXMenuRole
                && find(e, depth: 2, { text($0, kAXRoleAttribute) == kAXMenuItemRole && text($0, kAXTitleAttribute) == "Rename" }) != nil
        }
        if let hit { return hit }
    }
    return nil
}

func contextMenu(_ dir: URL) throws {
    let name = "menu.txt"
    try write("untouched", to: dir.appendingPathComponent(name))
    try launch(opening: dir)
    let row = try fileRow(name)
    try select(row, name)
    // AXShowMenu on the row, then on its first cell; only when neither shows a menu, a right click.
    var how = "AXShowMenu on the row"
    var menu: AXUIElement?
    for (index, target) in ([row] + children(row).prefix(1)).enumerated() {
        if index == 1 { how = "AXShowMenu on the first cell of the row" }
        // The result of the action does not count: an open menu stops the app's run loop, so the call can
        // fail although the menu showed. Look for the menu first, try the next way only when there is none.
        _ = AXUIElementPerformAction(target, "AXShowMenu" as CFString)
        if let m = try? waitFor("", seconds: 3, { popupMenu() }) {
            menu = m
            break
        }
    }
    if menu == nil {
        guard let point = center(of: row) else { throw Failure("AXShowMenu opened no menu and the row has no position to right-click") }
        try click(point, right: true, before: "the right click on \(name)")
        how = "a right click (AXShowMenu opened nothing)"
        menu = try waitFor("the context menu of \(name)") { popupMenu() }
    }
    print("   the menu was opened with \(how)")
    guard let opened = menu else { throw Failure("no context menu") }
    let present = Set(children(opened).map { text($0, kAXTitleAttribute) }.filter { !$0.isEmpty })
    let wanted = ["Open", "Quick Look", "Show in Finder", "Rename", "Duplicate", "Copy", "Cut", "Copy Path", "Move to Trash"]
    let missing = wanted.filter { !present.contains($0) }
    guard missing.isEmpty else { throw Failure("the context menu of \(name) lacks \(missing); it has \(present.sorted())") }
    print("   the menu has \(wanted.joined(separator: ", "))")
    try key(53, before: "Esc to close the menu")
    try waitUntil("the context menu to close") { popupMenu() == nil }
    guard names(in: dir) == [name], read(dir.appendingPathComponent(name)) == "untouched" else {
        throw Failure("the folder changed while the menu was open and closed: \(names(in: dir))")
    }
    print("   closed with Esc, nothing was run, the folder is as it was")
}

// MARK: Run

let all: [(name: String, run: (URL) throws -> Void)] = [
    ("inspector", inspector), ("rename", rename), ("copy-conflict", copyConflict), ("context-menu", contextMenu),
]
let chosen = requested.isEmpty ? all : all.filter { requested.contains($0.name) }
var results: [(name: String, problem: String?)] = []   // problem nil: passed
for (index, scenario) in chosen.enumerated() {
    print("\(index + 1). \(scenario.name)")
    let dir = root.appendingPathComponent(scenario.name)
    var problem: String?
    do {
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try scenario.run(dir)
    } catch let failure as Failure {
        problem = failure.message
    } catch {
        problem = "\(error)"
    }
    if let problem {
        print("   FAIL: \(problem)")
        keepEvidence(scenario.name)
    } else {
        print("   PASS")
    }
    quit()
    results.append((scenario.name, problem))
}

print("\nSummary:")
for result in results { print("  \(result.problem == nil ? "PASS" : "FAIL")  \(result.name)\(result.problem.map { ": \($0)" } ?? "")") }
let failed = results.filter { $0.problem != nil }.count
print(failed == 0 ? "PASS (\(results.count) scenarios)" : "FAIL (\(failed) of \(results.count) scenarios)")
exit(failed == 0 ? 0 : 1)
