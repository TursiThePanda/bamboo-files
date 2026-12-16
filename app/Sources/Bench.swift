import AppKit

/// Temporary measurement (BAM-67): BAMBOO_BENCH=<file> zooms the first window twice and writes how long
/// each main-thread run loop pass took during the animation.
@MainActor enum Bench {
    private static var durs: [Double] = []
    private static var recording = false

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
        var out = ""
        func phase(_ name: String, _ after: Double, _ act: @escaping @MainActor () -> Void, _ next: @escaping @MainActor () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + after) {
                MainActor.assumeIsolated {
                    durs = []; recording = true
                    act()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        MainActor.assumeIsolated {
                            recording = false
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
