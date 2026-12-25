import Foundation

// VolumeGate: a volume that does not answer holds a few threads, never all of them.
var failed = 0
@MainActor func check(_ ok: Bool, _ text: String) { if ok { print("ok   \(text)") } else { print("FAIL \(text)"); failed += 1 } }

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0, top = 0
    func up() { lock.withLock { n += 1; top = max(top, n) } }
    func down() { lock.withLock { n -= 1 } }
    var now: Int { lock.withLock { n } }
    var most: Int { lock.withLock { top } }
}
func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }

// Paths under /dead are one volume, under /other another, everything else is the start-up disk.
let gate = VolumeGate(volumeOf: { $0.hasPrefix("/dead") ? "/dead" : $0.hasPrefix("/other") ? "/other" : nil })
let dead = URL(fileURLWithPath: "/dead/x", isDirectory: false), other = URL(fileURLWithPath: "/other/x", isDirectory: false)
let home = URL(fileURLWithPath: "/Users/x", isDirectory: false)

// The volume is silent: every question that reaches it stays there until `answer` is signalled.
let answer = DispatchSemaphore(value: 0)
let out = Counter(), done = Counter()
var tasks: [Task<Void, Never>] = []
for _ in 0..<40 {
    tasks.append(Task { _ = try? await gate.run(on: dead) { out.up(); answer.wait(); out.down(); done.up() } })
}
await pause(300)
check(out.now == VolumeGate.detailSlots, "of 40 small questions \(VolumeGate.detailSlots) are out on the silent volume (\(out.now))")
check(gate.state(of: dead).waiting == 40 - VolumeGate.detailSlots, "the others wait in line (\(gate.state(of: dead).waiting))")

var listings: [Task<Void, Never>] = []
for _ in 0..<10 {
    listings.append(Task { _ = try? await gate.run(on: dead, .listing) { out.up(); answer.wait(); out.down(); done.up() } })
}
await pause(300)
check(out.now == VolumeGate.slots, "listings take the places left to them, \(VolumeGate.slots) in all (\(out.now))")
check(gate.placeNow(on: dead, .listing) == nil, "a caller that does not wait gets no place")

let elsewhere = try? await gate.run(on: other) { 7 }
check(elsewhere == 7, "another volume answers meanwhile")
let local = try? await gate.run(on: home) { 8 }
check(local == 8, "and so does the start-up disk, which has no line")
let remote = try? await gate.run(on: URL(string: "sftp://host/dead/x")!) { 9 }
check(remote == 9, "an address that is no file has no line")

// Cancelled callers leave the line at once.
let before = gate.state(of: dead).waiting
for t in tasks.suffix(20) { t.cancel() }
await pause(200)
check(gate.state(of: dead).waiting == before - 20, "20 cancelled callers left the line (\(before) -> \(gate.state(of: dead).waiting))")

// The volume answers again: everyone left gets through, never more than the places at once.
for _ in 0..<60 { answer.signal() }
for t in tasks + listings { await t.value }
check(done.now == 30, "when the volume answers the 30 that still waited or ran are done (\(done.now))")
check(out.most <= VolumeGate.slots, "never more than \(VolumeGate.slots) at once (\(out.most))")
check(gate.state(of: dead) == (0, 0), "and the line is empty")
let free = gate.placeNow(on: dead)
check(free != nil, "a caller that does not wait gets a place now")
free?()
check(gate.state(of: dead).running == 0, "and gives it back")

// Work that throws gives its place back too.
struct Broken: Error {}
for _ in 0..<20 { _ = try? await gate.run(on: dead) { throw Broken() } as Int }
check(gate.state(of: dead) == (0, 0), "work that fails gives its place back")

check(VolumeGate.mountPoint(of: "/Users/someone/file") == nil, "the home folder is on the start-up disk")
check(VolumeGate.mountPoint(of: "/System/Volumes/Data/Users") == nil, "and so is the data volume")

// Patience: a question that is not answered is waited for once, and briefly.
let never = DispatchSemaphore(value: 0)
let started = Date()
let first: Int? = Patience.ask("silent", wait: 0.3) { never.wait(); return 1 }
check(first == nil && -started.timeIntervalSinceNow < 1, "a question without an answer is given up after its time")
let again = Date()
let second: Int? = Patience.ask("silent", wait: 5) { 2 }
check(second == nil && -again.timeIntervalSinceNow < 0.2, "while it is out, the same question is not asked again and gives nil at once")
check(Patience.ask("another", wait: 5) { 3 } == 3, "another question is answered meanwhile")
never.signal()
await pause(200)
check(!Patience.isOut("silent") && Patience.ask("silent", wait: 5) { 4 } == 4, "once the late answer came the question can be asked again")
if failed > 0 { print("\(failed) failed"); exit(1) }
