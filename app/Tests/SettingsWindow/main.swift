// BAM-127: trial program for the Settings window's height. Not part of scripts/test.sh: it opens
// windows, so it needs a normal login session (not the waker's sandbox).
//
// The real SettingsWindowSizer in a real SwiftUI Settings scene, with the tabs in the toolbar; in a plain
// NSWindow with a hosting view the window does not follow the pane at all. It switches between panes of
// different heights and reads the window's bounds from the window server on a background thread, because a
// setFrame animation blocks the main one. For each switch it prints the heights the window went through.
// Exit: 0 all checks passed, 1 some failed, 3 no Settings window.
// Run: swiftc -swift-version 6 -target arm64-apple-macos26.0 app/Sources/SettingsWindowSizer.swift \
//      app/Tests/SettingsWindow/main.swift -o /tmp/settings-window-trial && /tmp/settings-window-trial
import AppKit
import SwiftUI

final class Shared: @unchecked Sendable {
    let lock = NSLock(); var number = 0; var step = -1; var switchedFlags: [Int: Bool] = [:]; var samples: [(t: Double, step: Int, top: Double, height: Double)] = []
}
let shared = Shared()
let steps: [(String, Int)] = [("medium", 1), ("short", 1), ("tall", 1), ("medium", 1), ("list", 1), ("list", 5), ("list", 20), ("medium", 1), ("tall", 1), ("list", 1), ("medium", 1)]
let started = Date()

/// Notes when the pane of a step is first drawn: the window has to move with it, not after it.
final class DrawLog: @unchecked Sendable { static let one = DrawLog(); let lock = NSLock(); var first: [Int: Double] = [:] }
struct DrawMark: NSViewRepresentable {
    func makeNSView(context: Context) -> Mark { Mark() }
    func updateNSView(_ view: Mark, context: Context) { view.needsDisplay = true }
    final class Mark: NSView {
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); needsDisplay = true }
        override func draw(_ dirtyRect: NSRect) {
            let now = Date().timeIntervalSince(started), step = shared.lock.withLock { shared.step }
            DrawLog.one.lock.withLock { if DrawLog.one.first[step] == nil { DrawLog.one.first[step] = now } }
        }
    }
}

@MainActor final class Model: ObservableObject { @Published var pane = "short"; @Published var rows = 1; static let one = Model() }

struct TrialView: View {
    @ObservedObject var model = Model.one
    @State private var metrics: PaneMetrics?
    @State private var heights: [String: CGFloat] = [:]
    var body: some View {
        TabView(selection: $model.pane) {
            ForEach(Self.tags, id: \.self) { tag in pane(tag) }
        }
        .frame(width: SettingsWindowSizer.width)
        .frame(minHeight: SettingsWindowSizer.minHeight, maxHeight: .infinity)
        .background(SettingsWindowSizer(pane: model.pane, metrics: metrics, heights: heights))
        // The same off-screen measurement as the app's, once after the window opens.
        .onAppear { PaneHeights.measureAll(Self.tags, known: { Set(heights.keys) }, view: { content($0) }, store: { heights[$0] = $1 }) }
        // A pane that is not shown has no settled measurement; the list's rows were changed behind it.
        .onChange(of: model.rows) { if model.pane != "list" { heights["list"] = PaneHeights.measure(content("list")) } }
    }
    static let tags = ["short", "medium", "list", "tall"]
    func content(_ tag: String) -> AnyView {
        switch tag {
        case "short": return AnyView(Form { Toggle("One", isOn: .constant(true)) ; Text("Short") ; Text("Third") }.formStyle(.grouped).scrollDisabled(true))
        case "medium": return AnyView(Form { Section("Options") { ForEach(0..<8, id: \.self) { Toggle("Option \($0)", isOn: .constant($0 % 2 == 0)) } }
            Section("More") { Text("A longer note that wraps over more than one line in a window that is four hundred and sixty points wide.").font(.callout) } }.formStyle(.grouped).scrollDisabled(true))
        case "list": return AnyView(VStack(alignment: .leading, spacing: 10) {
            List { ForEach(0..<model.rows, id: \.self) { Text("Row \($0)").frame(height: 30) } }.listStyle(.bordered)
                .frame(height: min(max(CGFloat(model.rows) * 46 + 8, 120), 320))
            Text("Drag to reorder.").font(.callout) }.padding(20))
        default: return AnyView(VStack(alignment: .leading) { ForEach(0..<60, id: \.self) { Text("Line \($0)") } }.padding(20))
        }
    }
    private func pane(_ tag: String) -> some View {
        SettingsPane(tag: tag, content: { content(tag).background(DrawMark()) }) { settled in metrics = settled; heights[settled.pane] = settled.content }
            .tabItem { Label(tag.capitalized, systemImage: "circle") }.tag(tag)
    }
}
struct Opener: View {
    @Environment(\.openSettings) private var openSettings
    var body: some View { Text("Bamboo test, closes by itself").padding(30).onAppear { NSApp.activate(); openSettings(); Task { @MainActor in await drive() } } }
}
@MainActor func drive() async {
    try? await Task.sleep(for: .milliseconds(1500))
    guard let w = NSApp.windows.first(where: { $0.isVisible && abs($0.frame.width - 460) < 1 }) else {
        print("FAIL no settings window: \(NSApp.windows.map { "\($0.title) \($0.frame)" })"); exit(3) }
    // Near the top, so that only the tall pane has to move the window up.
    if let v = w.screen?.visibleFrame { w.setFrameTopLeftPoint(NSPoint(x: v.midX - 230, y: v.maxY - 20)) }
    try? await Task.sleep(for: .milliseconds(200))
    shared.lock.withLock { shared.number = w.windowNumber }
    Thread.detachNewThread {
        while true {
            let (n, s) = shared.lock.withLock { (shared.number, shared.step) }
            if let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(n)) as? [[String: Any]])?.first,
               let b = info[kCGWindowBounds as String] as? [String: Double] {
                shared.lock.withLock { shared.samples.append((Date().timeIntervalSince(started), s, b["Y"] ?? 0, b["Height"] ?? 0)) }
            }
            usleep(8000)
        }
    }
    try? await Task.sleep(for: .milliseconds(200))
    print("reduce motion \(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion), start \(Model.one.pane) height \(w.frame.height), visible \(w.screen?.visibleFrame.height ?? 0)")
    for (i, s) in steps.enumerated() {
        // Rows are changed behind the pane that is shown (and given a moment), then the pane is switched.
        if Model.one.rows != s.1 && Model.one.pane != s.0 { shared.lock.withLock { shared.step = -2 }; Model.one.rows = s.1; try? await Task.sleep(for: .milliseconds(600)) }
        let sameRowsPane = Model.one.pane == s.0
        shared.lock.withLock { shared.step = i; shared.switchedFlags[i] = !sameRowsPane }
        Model.one.rows = s.1; Model.one.pane = s.0
        try? await Task.sleep(for: .milliseconds(1100))
    }
    let all = shared.lock.withLock { shared.samples }
    var rest: [String: Double] = [:], ok = true
    func check(_ pass: Bool, _ what: String) { if !pass { print("     FAIL \(what)"); ok = false } }
    for (i, s) in steps.enumerated() {
        let d = all.filter { $0.step == i }; guard let start = d.first, let first = all.last(where: { $0.t < start.t }) ?? d.first, let last = d.last else { continue }
        var path: [Double] = []; for x in d where path.last != x.height { path.append(x.height) }
        let changes = d.filter { $0.height != first.height }.first.map { $0.t - (d.first?.t ?? 0) } ?? 0
        let end = d.last(where: { $0.height != last.height })?.t ?? d.first!.t
        let tops = Set(d.map(\.top)).sorted()
        print(String(format: "%2d %@/%d  %.0f -> %.0f  values %d  begins %.0f ms  ends %.0f ms  tops %@", i, s.0, s.1, first.height, last.height, path.count, changes * 1000, (end - d.first!.t) * 1000, tops.count > 4 ? "\(tops.first!)..\(tops.last!) (\(tops.count))" : "\(tops)"))
        print("     " + path.map { String(Int($0)) }.joined(separator: " "))
        // One way only: a turn is a jump back or a second try. And in steps, when it goes far enough.
        let moves = zip(path, path.dropFirst()).map { $1 - $0 }
        check(moves.allSatisfy { $0 > 0 } || moves.allSatisfy { $0 < 0 }, "goes one way")
        if abs(last.height - first.height) > 40, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            check(path.count > 5, "animated")
        }
        // The new pane and the window's first move belong together, also on the first visit: two or three
        // frames apart at most. (0.9.0 build 4 blocked the main thread and drew the pane 0.4 s late.)
        // A change of the shown pane's content (rows) is not a switch.
        if shared.switchedFlags[i] == true && abs(last.height - first.height) > 1 {
            let gap = (start.t + changes - (DrawLog.one.lock.withLock { DrawLog.one.first[i] } ?? 0)) * 1000
            check(abs(gap) <= 50, String(format: "pane and window move together (%.0f ms apart)", gap))
        }
        check(last.height <= (w.screen?.visibleFrame.height ?? .infinity), "fits the screen")
        let key = "\(s.0)/\(s.1)"
        check(abs(rest[key, default: last.height] - last.height) < 1, "same height as at the last visit")
        rest[key] = last.height
    }
    check((rest["list/1"] ?? 0) < (rest["list/5"] ?? 0) && (rest["list/5"] ?? 0) < (rest["list/20"] ?? 0), "the list grows with its rows")
    exit(ok ? 0 : 1)
}
struct TrialApp: App {
    init() { NSApplication.shared.setActivationPolicy(.regular) }
    var body: some Scene {
        Window("Test", id: "test") { Opener() }
        Settings { TrialView() }
    }
}
setvbuf(stdout, nil, _IOLBF, 0)
TrialApp.main()
