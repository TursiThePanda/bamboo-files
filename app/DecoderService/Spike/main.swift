import Foundation
import IOSurface

// BAM-8 stage 1 spike client. Main executable of a throwaway app bundle that has
// Contents/XPCServices/Bamboo Decoder.xpc (scripts/decoder-spike.sh builds and runs it). Not shipped.
func ms(_ t: UInt64) -> Double { Double(t) / 1e6 }
func now() -> UInt64 { clock_gettime_nsec_np(CLOCK_UPTIME_RAW) }

nonisolated(unsafe) let conn = NSXPCConnection(serviceName: "cz.red-panda.bamboo.decoder")
conn.remoteObjectInterface = NSXPCInterface(with: DecoderProtocol.self)
nonisolated(unsafe) var interrupted = 0   // a spike: one thread, read after the calls
conn.interruptionHandler = { @Sendable in interrupted += 1 }
conn.resume()
let errs = NSLock()
nonisolated(unsafe) var lastError = ""   // guarded by `errs`
func clearError() { errs.lock(); lastError = ""; errs.unlock() }
func currentError() -> String { errs.lock(); defer { errs.unlock() }; return lastError }
func proxy() -> DecoderProtocol {
    conn.remoteObjectProxyWithErrorHandler { e in errs.lock(); lastError = "\(e)"; errs.unlock() } as! DecoderProtocol
}
/// One call; nil when the connection reports an error or nothing arrives within `timeout` seconds.
func call<T>(timeout: Double = 20, _ body: (DecoderProtocol, @escaping (T) -> Void) -> Void) -> T? {
    let sem = DispatchSemaphore(value: 0)
    let box = NSMutableArray()
    body(proxy()) { box.add($0); sem.signal() }
    let deadline = DispatchTime.now() + timeout
    while sem.wait(timeout: .now() + 0.005) == .timedOut {
        if !currentError().isEmpty || DispatchTime.now() > deadline { return nil }
    }
    return box.firstObject as? T
}

struct Hello { let pid: Int32; let refused: Bool }
func hello(_ probe: String) -> Hello? {
    let r: [Int]? = call { p, done in p.hello(probePath: probe) { done([Int($0), $1 ? 1 : 0]) } }
    return r.map { Hello(pid: Int32($0[0]), refused: $0[1] == 1) }
}

let probe = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/etc/hosts"
let t0 = now()
guard let first = hello(probe) else { print("FAIL: service did not start: \(currentError())"); exit(1) }
print("cold start + first call: \(String(format: "%.1f", ms(now() - t0))) ms; service pid \(first.pid), client pid \(getpid())")
print("sandbox refuses to open \(probe) by path: \(first.refused)")

for _ in 0..<200 { _ = hello(probe) }
let n = 5000
var t = now()
for _ in 0..<n { _ = hello(probe) }
print(String(format: "round trip (hello): %.3f ms avg over %d", ms(now() - t) / Double(n), n))

// fd pass: the service cannot open this file by path, it reads through the descriptor
let path = NSTemporaryDirectory() + "decoder-spike.bin"
try! Data((0..<65536).map { UInt8($0 & 0xff) }).write(to: URL(fileURLWithPath: path))
func head() -> Data? {
    let fh = try! FileHandle(forReadingFrom: URL(fileURLWithPath: path))
    defer { try? fh.close() }
    return call { p, done in p.readHead(of: fh, count: 16) { done($0 ?? Data()) } }
}
print("fd pass: first bytes \(head().map { Array($0) } ?? [])")
t = now()
for _ in 0..<n { _ = head() }
print(String(format: "round trip with fd: %.3f ms avg over %d", ms(now() - t) / Double(n), n))
try? FileManager.default.removeItem(atPath: path)

// IOSurface back
for (w, h) in [(256, 256), (1024, 1024), (4000, 3000)] {
    let count = w >= 4000 ? 200 : 1000
    func surface() -> IOSurface? { call { p, done in p.makeSurface(width: w, height: h) { if let s = $0 { done(s) } } } }
    guard let s = surface() else { print("FAIL: surface \(w)x\(h): \(currentError())"); continue }
    s.lock(options: .readOnly, seed: nil)
    let px = s.baseAddress.load(fromByteOffset: 100, as: UInt8.self)
    s.unlock(options: .readOnly, seed: nil)
    t = now()
    for _ in 0..<count { _ = surface() }
    print(String(format: "IOSurface %dx%d: %.3f ms avg over %d (pixel byte 0x%02x, %d x %d)", w, h, ms(now() - t) / Double(count), count, px, s.width, s.height))
}

// crash and restart
clearError()
proxy().crash()
Thread.sleep(forTimeInterval: 0.5)
clearError()
let tr = now()
if let again = hello(probe) {
    print("after crash: interruption handler fired \(interrupted)x; next call ok, new pid \(again.pid) (was \(first.pid)), \(String(format: "%.1f", ms(now() - tr))) ms including restart")
} else {
    print("after crash: next call FAILED: \(currentError())")
}
exit(0)
