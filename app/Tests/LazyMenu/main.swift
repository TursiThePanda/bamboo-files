import AppKit
import SwiftUI

// BAM-147: a context menu that is not open builds nothing; a job that never answers frees its slot.
nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok   \(what)" : "FAIL \(what)"); if !ok { failures += 1 } }

nonisolated(unsafe) var built = 0
func items() -> Text { built += 1; return Text("item") }

// The way SwiftUI treats .contextMenu { ... } for a drawn cell: the block is run, the view it
// returns is made, and its body is only asked for when the menu opens.
let cell = Text("cell").contextMenu { LazyMenu { items() } }
let host = NSHostingView(rootView: cell)
host.frame = NSRect(x: 0, y: 0, width: 100, height: 40)
host.layoutSubtreeIfNeeded()
RunLoop.main.run(until: Date().addingTimeInterval(0.3))
check(built == 0 && LazyMenu<Text>.builds == 0, "drawn cell, menu never opened: no items built (\(built))")

// Control: a plain .contextMenu { items() } must build its items when drawn, so the check
// above proves something (the offscreen host does evaluate menu blocks).
built = 0
let plain = Text("cell").contextMenu { items() }
let plainHost = NSHostingView(rootView: plain)
plainHost.frame = NSRect(x: 0, y: 0, width: 100, height: 40)
plainHost.layoutSubtreeIfNeeded()
RunLoop.main.run(until: Date().addingTimeInterval(0.3))
check(built >= 1, "control: plain contextMenu builds its items when drawn (\(built))")
built = 0

// Opened: the body is evaluated and builds the items, once.
let open = NSHostingView(rootView: LazyMenu { items() })
open.frame = NSRect(x: 0, y: 0, width: 100, height: 40)
open.layoutSubtreeIfNeeded()
RunLoop.main.run(until: Date().addingTimeInterval(0.3))
check(built >= 1 && LazyMenu<Text>.builds >= 1, "menu body evaluated: items built (\(built))")

// A job that never answers: the timeout ends it with nil, cancels it, and frees the gate's slot.
let gate = AsyncGate(slots: 1)
nonisolated(unsafe) var cancelled = 0
func hang(_ timeout: TimeInterval) async throws -> Int? {
    try await gate.run {
        try await cancellableJob(timeout: timeout) { (_: @escaping @Sendable (Int?) -> Void) in { cancelled += 1 } }
    }
}
func finishFast() async throws -> Int? {
    try await gate.run { try await cancellableJob(timeout: 5) { (done: @escaping @Sendable (Int?) -> Void) in done(7); return {} } }
}
Task { @MainActor in
    let a = try? await hang(0.2)
    check(a == .some(nil) && cancelled == 1, "timeout: nil, job cancelled")
    check((try? await finishFast()) == .some(7), "slot free after the timeout, next job answers")

    // A waiter that is cancelled leaves the line; the job in progress, when cancelled, is cancelled and frees the slot.
    let running = Task { try await hang(30) }
    try? await Task.sleep(nanoseconds: 100_000_000)
    let waiting = Task { try await hang(30) }
    try? await Task.sleep(nanoseconds: 100_000_000)
    waiting.cancel()
    check((try? await waiting.value) == nil && cancelled == 1, "waiting cell cancelled: leaves the line, never started")
    running.cancel()
    check((try? await running.value) == nil, "running job cancelled: throws")
    check(cancelled == 2, "running job cancelled: Quick Look request cancelled")
    check((try? await finishFast()) == .some(7), "slot free after cancellation")

    // A job that fails (answers nil) frees the slot too.
    let failed = try? await gate.run { try await cancellableJob(timeout: 5) { (done: @escaping @Sendable (Int?) -> Void) in done(nil); return {} } }
    check(failed == .some(nil), "error answer: nil")
    check((try? await finishFast()) == .some(7), "slot free after an error")

    // One stuck request does not stop the others when there are several slots.
    let two = AsyncGate(slots: 2)
    let stuck = Task { try await two.run { try await cancellableJob(timeout: 30) { (_: @escaping @Sendable (Int?) -> Void) in {} } } }
    try? await Task.sleep(nanoseconds: 100_000_000)
    for _ in 0..<5 {
        let v = try? await two.run { try await cancellableJob(timeout: 5) { (done: @escaping @Sendable (Int?) -> Void) in done(1); return {} } }
        check(v == .some(1), "other thumbnails go on beside a stuck one")
    }
    stuck.cancel()
    print(failures == 0 ? "ALL OK" : "\(failures) FAILED")
    exit(failures == 0 ? 0 : 1)
}
RunLoop.main.run(until: Date().addingTimeInterval(60))
print("FAIL timed out")
exit(1)
