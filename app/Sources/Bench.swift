import AppKit

/// Temporary measurement (BAM-67): BAMBOO_BENCH=<file> zooms the first window twice and writes how long
/// each main-thread run loop pass took during the animation.
@MainActor enum Bench {
    private static var durs: [Double] = []
    private static var recording = false
    private static var counts: [String: Int] = [:]
    private static var times: [String: Double] = [:]
    private static var resizeAt: [CFAbsoluteTime] = []
    private static var token: NSObjectProtocol?

    /// Counts a call (and the milliseconds since `start`) while a phase is recording.
    static func count(_ name: String, since start: CFAbsoluteTime? = nil) {
        guard recording else { return }
        counts[name, default: 0] += 1
        if let start { times[name, default: 0] += (CFAbsoluteTimeGetCurrent() - start) * 1000 }
    }

    static func run(_ path: String) {
        var t0: CFAbsoluteTime = 0
        let obs = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { _, act in
            if act == .afterWaiting { t0 = CFAbsoluteTimeGetCurrent() }
            else if t0 > 0 {
                let d = (CFAbsoluteTimeGetCurrent() - t0) * 1000
                t0 = 0
                MainActor.assumeIsolated { if recording { durs.append(d) } }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), obs, .commonModes)
        token = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { if recording { resizeAt.append(CFAbsoluteTimeGetCurrent()) } }
        }
        var out = ""
        func phase(_ name: String, _ after: Double, _ act: @escaping @MainActor () -> Void, _ next: @escaping @MainActor () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + after) {
                MainActor.assumeIsolated {
                    durs = []; counts = [:]; times = [:]; resizeAt = []; recording = true
                    act()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        MainActor.assumeIsolated {
                            recording = false
                            let gaps = zip(resizeAt.dropFirst(), resizeAt).map { ($0 - $1) * 1000 }
                            let span = (resizeAt.last ?? 0) - (resizeAt.first ?? 0)
                            out += "  didResize=\(resizeAt.count) over \(Int(span * 1000))ms, longest gaps=\(gaps.sorted(by: >).prefix(5).map { String(format: "%.1f", $0) })\n"
                            out += "  counts=\(counts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }) ms=\(times.sorted { $0.key < $1.key }.map { "\($0.key)=\(Int($0.value))" })\n"
                            let s = durs.sorted(by: >)
                            let total = durs.reduce(0, +)
                            out += "\(name): passes=\(durs.count) busy=\(Int(total))ms slow(>8ms)=\(durs.filter { $0 > 8 }.count) worst=\(s.prefix(8).map { String(format: "%.1f", $0) })\n"
                            next()
                        }
                    }
                }
            }
        }
        guard let w = NSApp.windows.first(where: { $0.styleMask.contains(.resizable) && $0.isVisible }) else {
            try? "no window\n".write(toFile: path, atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
            return
        }
        let back = w.frame
        phase("idle", 1, {}) {
            phase("zoom", 0.5, { w.zoom(nil) }) {
                phase("unzoom", 0.5, { w.setFrame(back, display: true, animate: true) }) {
                    out += "frame \(w.frame)\n"
                    try? out.write(toFile: path, atomically: true, encoding: .utf8)
                    NSApp.terminate(nil)
                }
            }
        }
    }
}
