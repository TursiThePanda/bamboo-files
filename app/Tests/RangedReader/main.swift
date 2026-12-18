import Foundation

// Run with scripts/test.sh. Compiled with DocumentDecoding.swift and DecoderProtocol.swift: the
// blocks the decoder service keeps of a video it reads in parts (BAM-101, BAM-102). The source
// is a fake that serves a known byte pattern.

nonisolated(unsafe) var failures = 0   // checks run on the main thread only
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

/// The byte at `i` of every fake file.
func byte(_ i: Int64) -> UInt8 { UInt8(truncatingIfNeeded: i % 251) }
func pattern(_ offset: Int64, _ n: Int) -> Data { Data((0..<n).map { byte(offset + Int64($0)) }) }

final class FakeSource: NSObject, RangeSource, @unchecked Sendable {
    let size: Int64
    /// Sends at most this many bytes per answer (nil: as asked).
    let cap: Int?
    private let lock = NSLock()
    private var asked: [(Int64, Int)] = []
    init(size: Int64, cap: Int? = nil) { self.size = size; self.cap = cap }
    var asks: [(Int64, Int)] { lock.withLock { asked } }
    func read(offset: Int64, length: Int, reply: @escaping (Data?) -> Void) {
        lock.withLock { asked.append((offset, length)) }
        let n = max(0, min(min(length, cap ?? length), Int(size - offset)))
        reply(pattern(offset, n))
    }
}

func reader(_ source: FakeSource) -> DocumentDecoding.RangedReader {
    DocumentDecoding.RangedReader(source: source, size: source.size, seconds: 30, isGone: { false })
}

let block = RangedMedia.block
let mib = 1 << 20

// A read inside the file: whole blocks are asked for, the bytes are the file's.
do {
    let s = FakeSource(size: 10 << 20)
    let r = reader(s)
    let d = r.read(offset: 1000, length: 100)
    check(d == pattern(1000, 100), "a small read returns exactly the bytes asked")
    check(s.asks.count == 1 && s.asks[0].0 == 0 && s.asks[0].1 == block, "the phone was asked for the whole block: \(s.asks)")
    check(r.read(offset: 2000, length: 500) == pattern(2000, 500) && s.asks.count == 1, "the same block is served from memory")
    check(r.read(offset: Int64(block) - 10, length: 30) == pattern(Int64(block) - 10, 30) && s.asks.count == 2, "a read over a block boundary asks for the next block only")
    check(r.read(offset: -1, length: 10) == nil && r.read(offset: 10 << 20, length: 10) == nil, "outside the file: nil")
}

// A source that sends less than asked: what came is served, and nothing more is invented.
do {
    let s = FakeSource(size: 1 << 20, cap: 100_000)
    let r = reader(s)
    let d = r.read(offset: 0, length: 256 << 10)
    check(d == pattern(0, 100_000), "a short answer gives the bytes that came: \(d?.count ?? -1)")
    let more = r.read(offset: 100_000, length: 1000)
    check(more == pattern(100_000, 1000), "the rest is asked for on the next read: \(more?.count ?? -1)")
}

// The last block of a file is shorter than a block, and a read over the end stops at the end.
do {
    let size = Int64(3 * block + 3392)
    let s = FakeSource(size: size)
    let r = reader(s)
    let d = r.read(offset: size - 5000, length: 20_000)
    check(d == pattern(size - 5000, 5000), "a read over the end gets the bytes up to the end: \(d?.count ?? -1)")
    check(r.read(offset: size - 1, length: 10) == pattern(size - 1, 1), "the last byte alone")
    check(s.asks.allSatisfy { $0.0 + Int64($0.1) <= size }, "nothing was asked for past the end: \(s.asks)")
    let again = s.asks.count
    check(r.read(offset: size - 100, length: 100) == pattern(size - 100, 100) && s.asks.count == again, "the short last block counts as whole in memory")
}


print(failures == 0 ? "all RangedReader tests passed" : "\(failures) RangedReader test(s) FAILED")
exit(failures == 0 ? 0 : 1)
