import Foundation

// BAM-150: a local folder's tab title never waits for the disk; the real name arrives later.
nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok   \(what)" : "FAIL \(what)"); if !ok { failures += 1 } }

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]
    private var name = "Disk"
    func hit(_ path: String) -> String { lock.withLock { counts[path, default: 0] += 1; return name } }
    func count(_ path: String) -> Int { lock.withLock { counts[path] ?? 0 } }
    func rename(_ to: String) { lock.withLock { name = to } }
}
let counter = Counter()
let names = LocalNames(resolve: { path in
    Thread.sleep(forTimeInterval: 0.2)   // a slow disk
    return counter.hit(path)
})

/// Waits (running the main queue) until the next name arrives.
@MainActor func waitForArrival() async {
    await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
        names.onArrival = { names.onArrival = nil; c.resume() }
    }
}

let root = URL(fileURLWithPath: "/")
let desk = URL(fileURLWithPath: "/Users/x/Desktop")
let t0 = Date()
let first = await MainActor.run { () -> (String, String) in (names.title(for: root), names.title(for: desk)) }
check(Date().timeIntervalSince(t0) < 0.15, "the first question returns at once, not after the slow disk")
check(first.0 == "/" && first.1 == "Desktop", "the first answer is the folder's own name (\(first))")

let v0 = await MainActor.run { names.version }
await waitForArrival()
// Both names were asked; wait for the other one too if it has not come yet.
var seen = await MainActor.run { names.version }
while seen < v0 + 2 {
    try? await Task.sleep(nanoseconds: 50_000_000)
    seen = await MainActor.run { names.version }
}
check(await MainActor.run { names.version } >= v0 + 2, "each arriving name raises version, so views draw again")
check(await MainActor.run { names.title(for: root) } == "Disk", "afterwards the real name is shown")
check(counter.count("/") == 1 && counter.count("/Users/x/Desktop") == 1, "one question per path")

for _ in 0..<5 { _ = await MainActor.run { names.title(for: root) } }
try? await Task.sleep(nanoseconds: 400_000_000)
check(counter.count("/") == 1, "asking again and again does not ask the disk again (\(counter.count("/")))")

// Forgetting (a reload, a renamed volume): the old name stays, the disk is asked once more.
counter.rename("Macintosh HD")
let vBefore = await MainActor.run { names.version }
let stale = await MainActor.run { () -> String in names.forget(); return names.title(for: root) }
check(stale == "Disk", "after forgetting the known name stays until the new one arrives (\(stale))")
check(await MainActor.run { names.version } > vBefore, "forgetting raises version")
while counter.count("/") < 2 { try? await Task.sleep(nanoseconds: 50_000_000) }
try? await Task.sleep(nanoseconds: 300_000_000)
check(await MainActor.run { names.title(for: root) } == "Macintosh HD", "the new name replaces the old one")
check(counter.count("/") == 2, "asked once more after forgetting, once (\(counter.count("/")))")

print(failures == 0 ? "all passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
