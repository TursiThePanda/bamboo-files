import Foundation

// BAM-101: a frame of a video on a phone, without copying the video. The decoder service asks
// for the parts of the file it needs (it is a stranger's file: the service keeps its own limits,
// see RangedMedia and DocumentDecoding.RangedReader); this file is the app's end of those asks.
// Every part is a request of its own to the phone, in the background, so the user's listings and
// copies go between the parts. Nothing of the video is kept: the parts pass through a temporary
// file that is deleted at once, and only the finished small picture goes into the cache.

/// Reads the parts of one video on one phone, for one job of MTPThumbs. The limits (bytes, the
/// phone's time, the size of one part, nothing outside the file) are kept here too, whatever
/// the decoder service asks for.
final class MTPVideoReader: @unchecked Sendable {
    /// Why the reader stopped giving bytes, if it did.
    enum Stop: Sendable, Equatable {
        /// A limit was reached: this video keeps its icon.
        case overBudget
        /// The phone cannot read parts (or past 4 GiB): this video keeps its icon.
        case noPartial
        /// The request was dropped (the row scrolled away, the decoder gave up, the job ended).
        case dropped
        /// The phone did not answer or is gone.
        case phone
    }

    let path: String, size: Int64
    private let client: MTPClient
    private let cancelled: @Sendable () -> Bool
    private let holdWhile: @Sendable () -> Bool
    private let started = DispatchTime.now().uptimeNanoseconds
    private let lock = NSLock()
    private var stopped = false
    private var why: Stop?
    private var bytes = 0, reads = 0, phoneMilliseconds = 0, inFlight = 0
    private var touchedTail = false

    init(client: MTPClient, path: String, size: Int64, cancelled: @escaping @Sendable () -> Bool,
         holdWhile: @escaping @Sendable () -> Bool) {
        self.client = client; self.path = path; self.size = size
        self.cancelled = cancelled; self.holdWhile = holdWhile
    }

    /// Up to `length` bytes from `offset`; empty at or after the end; nil when they cannot be
    /// had (`stop` says why). Blocks the thread (it waits for the phone's channel).
    func read(offset: Int64, length: Int) -> Data? {
        guard offset >= 0, length > 0 else { return nil }
        if offset >= size { return Data() }
        let n = lock.withLock { () -> Int? in
            if stopped || why != nil { return nil }
            if bytes >= RangedMedia.maxBytes || Double(phoneMilliseconds) >= RangedMedia.phoneSeconds * 1000 {
                why = .overBudget
                return nil
            }
            inFlight += 1
            return min(length, RangedMedia.chunk, RangedMedia.maxBytes - bytes, Int(min(size - offset, Int64(RangedMedia.chunk))))
        }
        guard let n else { return nil }
        defer { lock.withLock { inFlight -= 1 } }
        let temp = PhoneThumbCache.temporary()
        defer { try? FileManager.default.removeItem(at: temp) }
        PhoneThumbCache.ensureDirectory()
        do {
            let got = try client.range(path, offset: offset, length: n, to: temp,
                                       cancelled: { [self] in isDropped || cancelled() || !client.isAlive }, holdWhile: holdWhile)
            guard got.bytes > 0, let data = try? Data(contentsOf: temp), data.count == got.bytes else {
                // The phone said nothing came back for a part inside the file: not a good sign,
                // and asking again for the same part would loop.
                finish(.phone)
                return nil
            }
            lock.withLock {
                bytes += data.count
                reads += 1
                phoneMilliseconds += got.milliseconds
                if size > 8 << 20, offset + Int64(data.count) >= size - (4 << 20) { touchedTail = true }
            }
            return data
        } catch is CancellationError {
            // A phone that went away also ends the wait (a copy may hold the channel for ever).
            finish(client.isAlive ? .dropped : .phone)
        } catch is MTPNoPartial {
            finish(.noPartial)
        } catch {
            finish(.phone)
        }
        return nil
    }

    private func finish(_ reason: Stop) { lock.withLock { if why == nil { why = reason } } }
    private var isDropped: Bool { lock.withLock { stopped } }

    /// The decoder is done (or gave up): parts still waiting for the channel are dropped.
    func end() { lock.withLock { stopped = true } }

    var stop: Stop? { lock.withLock { why } }
    /// A part was still waiting for the phone's channel (a copy or a listing went first) when
    /// the decoder ran out of time: the video is not at fault, ask again later.
    var wasWaiting: Bool { lock.withLock { inFlight > 0 } || seconds >= RangedMedia.seconds - 2 }
    var seconds: Double { Double(DispatchTime.now().uptimeNanoseconds - started) / 1e9 }
    /// What was read, for the measurement of BAM-101.
    var summary: (reads: Int, bytes: Int, phoneMilliseconds: Int, touchedTail: Bool) {
        lock.withLock { (reads, bytes, phoneMilliseconds, touchedTail) }
    }
}
