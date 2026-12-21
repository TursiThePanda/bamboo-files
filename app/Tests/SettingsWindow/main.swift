// BAM-127: trial program for the Settings window's height. Not part of scripts/test.sh: it opens a
// window, so it needs a normal login session (not the waker's sandbox).
//
// It opens a window with the real SettingsWindowSizer (app/Sources/SettingsWindowSizer.swift) around a
// TabView of stand-in panes of different heights (short, medium, a list of 1, 5 and 20 rows, and one
// taller than the screen), switches between them there and back, and every ~16 ms writes the time and
// the window's frame to the log file. At the end it checks the log and prints one line per check.
// Usage: settings-window-trial <log file>
// Exit: 0 all checks passed, 1 some failed, 2 wrong call.
import AppKit
import SwiftUI

setvbuf(stdout, nil, _IOLBF, 0)

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: settings-window-trial <log file>\n".utf8))
    exit(2)
}
let logPath = CommandLine.arguments[1]

@MainActor
final class Model: ObservableObject {
    @Published var pane = "short"
    @Published var rows = 1
}

/// The same height rule as the Servers list, for the stand-in list panes.
func listHeight(rows: Int) -> CGFloat { min(max(CGFloat(rows) * 46 + 8, 120), 320) }

struct TrialView: View {
    @ObservedObject var model: Model
    @State private var metrics: PaneMetrics?

    var body: some View {
        TabView(selection: $model.pane) {
            pane("short") { Form { Text("Short") ; Toggle("One", isOn: .constant(true)) }.formStyle(.grouped).scrollDisabled(true) }
            pane("medium") {
                Form { ForEach(0..<8, id: \.self) { Toggle("Option \($0)", isOn: .constant($0 % 2 == 0)) } }
                    .formStyle(.grouped).scrollDisabled(true)
            }
            pane("list") {
                VStack(alignment: .leading, spacing: 10) {
                    List { ForEach(0..<model.rows, id: \.self) { Text("Row \($0)").frame(height: 30) } }
                        .listStyle(.bordered).alternatingRowBackgrounds()
                        .frame(height: listHeight(rows: model.rows))
                    Text("Drag to reorder.").font(.callout)
                }.padding(20)
            }
            pane("tall") {
                VStack(alignment: .leading) { ForEach(0..<60, id: \.self) { Text("Line \($0)") } }.padding(20)
            }
        }
        .frame(width: SettingsWindowSizer.width)
        .frame(minHeight: SettingsWindowSizer.minHeight, maxHeight: .infinity)
        .background(SettingsWindowSizer(metrics: metrics?.pane == model.pane ? metrics : nil))
    }

    private func pane<C: View>(_ tag: String, @ViewBuilder content: () -> C) -> some View {
        SettingsPane(tag: tag, content: content) { metrics = $0 }
            .tabItem { Label(tag.capitalized, systemImage: "circle") }
            .tag(tag)
    }
}

struct Sample { var t: Double; var frame: NSRect; var pane: String; var rows: Int }

@MainActor
func run() {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let model = Model()
    let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 460, height: 300),
                          styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    window.contentView = NSHostingView(rootView: TrialView(model: model))
    window.makeKeyAndOrderFront(nil)
    app.activate()

    let start = Date()
    var samples: [Sample] = []
    var text = "t_ms x y width height pane rows\n"
    Timer.scheduledTimer(withTimeInterval: 0.016, repeats: true) { _ in
        MainActor.assumeIsolated {
            let t = Date().timeIntervalSince(start)
            let f = window.frame
            samples.append(Sample(t: t, frame: f, pane: model.pane, rows: model.rows))
            text += String(format: "%.0f %.1f %.1f %.1f %.1f %@ %d\n", t * 1000, f.minX, f.minY, f.width, f.height, model.pane, model.rows)
        }
    }

    // (pane, rows) in order; each stays 1.2 s, so the animation and the settling are over before the next.
    let steps: [(String, Int)] = [("short", 1), ("medium", 1), ("list", 1), ("list", 5), ("list", 20), ("tall", 1),
                                  ("short", 1), ("tall", 1), ("list", 20), ("medium", 1), ("list", 1), ("short", 1),
                                  ("medium", 1), ("list", 5), ("short", 1)]
    var marks: [(index: Int, t: Double)] = []
    for (i, step) in steps.enumerated() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5 + Double(i) * 1.2) {
            marks.append((i, Date().timeIntervalSince(start)))
            model.pane = step.0
            model.rows = step.1
        }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5 + Double(steps.count) * 1.2 + 0.5) {
        try? text.write(toFile: logPath, atomically: true, encoding: .utf8)
        exit(check(steps: steps, marks: marks, samples: samples, window: window) ? 0 : 1)
    }
    app.run()
}

@MainActor
func check(steps: [(String, Int)], marks: [(index: Int, t: Double)], samples: [Sample], window: NSWindow) -> Bool {
    var ok = true
    func report(_ pass: Bool, _ what: String) { print((pass ? "PASS " : "FAIL ") + what); if !pass { ok = false } }
    let ceiling = (window.screen ?? NSScreen.main)?.visibleFrame.height ?? 0
    var rest: [String: [CGFloat]] = [:]
    for (n, mark) in marks.enumerated() {
        let end = n + 1 < marks.count ? marks[n + 1].t : samples.last?.t ?? mark.t
        let during = samples.filter { $0.t >= mark.t && $0.t < end }
        guard let last = during.last else { continue }
        let key = "\(steps[mark.index].0)/\(steps[mark.index].1)"
        rest[key, default: []].append(last.frame.height)
        // Top edge stays, unless the window had to move to fit the screen.
        let tops = during.map { $0.frame.maxY }
        let moved = (tops.max() ?? 0) - (tops.min() ?? 0)
        let fits = last.frame.height < ceiling - 1
        if let before = samples.last(where: { $0.t < mark.t }), fits, before.frame.height < ceiling - 1 {
            report(moved < 1, "step \(mark.index) \(key): top edge moved \(String(format: "%.1f", moved)) pt")
        }
        // The height goes one way only: no jump back and forth halfway.
        let heights = during.map { $0.frame.height }
        var turns = 0
        var direction: CGFloat = 0
        for (a, b) in zip(heights, heights.dropFirst()) where abs(b - a) > 0.01 {
            let d: CGFloat = b > a ? 1 : -1
            if direction != 0 && d != direction { turns += 1 }
            direction = d
        }
        report(turns == 0, "step \(mark.index) \(key): height changes direction \(turns) times")
        // Animated: more than one value between start and end, when the height changed at all.
        if let start = samples.last(where: { $0.t < mark.t })?.frame.height, abs(start - last.frame.height) > 40,
           !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let between = Set(heights.map { ($0 * 2).rounded() }).filter { $0 / 2 > min(start, last.frame.height) + 1 && $0 / 2 < max(start, last.frame.height) - 1 }
            report(between.count >= 3, "step \(mark.index) \(key): \(between.count) steps between \(Int(start)) and \(Int(last.frame.height)), not a jump")
        }
        if key.hasPrefix("tall") { report(last.frame.height <= ceiling + 0.5, "step \(mark.index) tall pane fits the screen (\(Int(last.frame.height)) of \(Int(ceiling)))") }
    }
    for (key, values) in rest.sorted(by: { $0.key < $1.key }) {
        let spread = (values.max() ?? 0) - (values.min() ?? 0)
        report(spread < 1, "\(key): same height every visit \(values.map { String(Int($0)) })")
    }
    if let a = rest["list/1"]?.first, let b = rest["list/5"]?.first, let c = rest["list/20"]?.first {
        report(a < b && b < c, "list grows with its rows: \(Int(a)) < \(Int(b)) < \(Int(c))")
    }
    return ok
}

MainActor.assumeIsolated { run() }
