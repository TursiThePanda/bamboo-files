import Foundation

// Run with scripts/test.sh. Compiled with MTPClient.swift, MTPThumbs.swift and the remote-client
// sources; the phone is a shell script that speaks mtp-session's protocol and logs the requests.

nonisolated(unsafe) var failures = 0   // checks run on the main thread only
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

signal(SIGPIPE, SIG_IGN)
guard CommandLine.arguments.count > 1 else { print("usage: mtp-thumbs-tests <scratch folder>"); exit(1) }
let root = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("mtp-thumbs-\(getpid())")
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
atexit { try? FileManager.default.removeItem(at: root) }   // also runs at exit(); a defer does not

let cacheDir = root.appendingPathComponent("cache")
PhoneThumbCache.use(directory: cacheDir)
PhoneThumbCache.ensureDirectory()
MTPThumbs.delay = .milliseconds(30)
MTPThumbs.pause = 0.6
MTPThumbs.laterDelay = .milliseconds(100)

let logURL = root.appendingPathComponent("log")
let script = root.appendingPathComponent("fake-mtp-session")
let source = """
#!/bin/zsh
log=$1
: > $log
print "ready\\tFake\\tSER"
while IFS=$'\\t' read -r op a b c d; do
  if [[ $op == range ]]; then print "range $a $b $c" >> $log; else print "$op $a" >> $log; fi
  case $op in
    list) while [[ $a == /gate* && ! -e $log.go ]]; do sleep 0.02; done; [[ $a == /gate* ]] || sleep 0.8; print "e\\tx\\tf\\t1\\t1"; print ok ;;
    thumb)
      case $a in
        *none*) print "err\\tnothumb\\tThe phone has no thumbnail for this file." ;;
        *fail*) print "err\\tio\\tThe phone did not send the thumbnail." ;;
        *) print -n "jpeg of $a" > $b; print "t\\t12\\t7"; print ok ;;
      esac ;;
    range)
      # A file of 3000000 bytes (100 MiB with "big" in the name); like the helper it never reads
      # past the end and cuts the ask to 4 MiB.
      case $a in
        *nopartial*) print "err\\tnopartial\\tThe phone cannot send parts of a file." ;;
        *gone*) print "err\\tgone\\tThe phone is no longer connected."; exit 3 ;;
        *)
          size=3000000; [[ $a == *big* ]] && size=104857600
          n=$c; (( n > 4194304 )) && n=4194304; (( b + n > size )) && n=$(( size - b )); (( n < 0 )) && n=0
          ms=3; [[ $a == *slowphone* ]] && ms=5000
          [[ $a == *pace* ]] && sleep 0.08
          [[ $a == *short* ]] && n=$(( n / 2 ))
          head -c $n /dev/zero > $d; print "t\\t$n\\t$ms"; print ok ;;
      esac ;;
    quit) exit 0 ;;
    *) print "err\\tinval\\tUnknown request." ;;
  esac
done
"""
try source.write(to: script, atomically: true, encoding: .utf8)
chmod(script.path, 0o755)

func started() -> [String] {
    ((try? String(contentsOf: logURL, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
}
func makeClient() throws -> MTPClient {
    try MTPClient(key: "SER", helper: script, arguments: [logURL.path])
}
func settle(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }
func waitFor(_ what: () -> Bool) -> Bool {
    for _ in 0..<500 { if what() { return true }; Thread.sleep(forTimeInterval: 0.01) }
    return false
}

/// The value once it has not changed for ten samples in a row (half a second), at most about 20 seconds.
func settled(_ sample: () -> Int) -> Int {
    var value = sample(), same = 0
    for _ in 0..<400 {
        Thread.sleep(forTimeInterval: 0.05)
        let now = sample()
        if now == value { same += 1; if same >= 10 { break } } else { value = now; same = 0 }
    }
    return value
}

final class Box<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    init(_ v: T) { value = v }
    func get() -> T { lock.withLock { value } }
    func set(_ v: T) { lock.withLock { value = v } }
}

/// Asks for a thumbnail on a task of its own; `answer()` waits for it.
final class Ask: @unchecked Sendable {
    let task: Task<URL?, Never>
    init(_ path: String, size: Int64 = 100, modified: Date? = Date(timeIntervalSince1970: 1_700_000_000)) {
        task = Task.detached { await MTPThumbs.file(serial: "SER", path: path, size: size, modified: modified) }
    }
    func answer() -> URL? {
        let sem = DispatchSemaphore(value: 0)
        let box = Box<URL?>(nil)
        Task.detached { box.set(await self.task.value); sem.signal() }
        sem.wait()
        return box.get()
    }
    func cancel() { task.cancel() }
}

func contents(_ url: URL?) -> String? { url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } }

let client = Box<MTPClient?>(nil)
func open() throws -> MTPClient {
    let c = try makeClient()
    client.set(c)
    MTPThumbs.clientFor = { _ in client.get() }
    return c
}

// A thumbnail comes from the phone once, then from the cache.
do {
    let c = try open()
    let file = Ask("/Internal/DCIM/a.jpg").answer()
    check(contents(file) == "jpeg of /Internal/DCIM/a.jpg", "the phone's bytes are in the cache file")
    check(file?.deletingLastPathComponent().resolvingSymlinksInPath().path == cacheDir.resolvingSymlinksInPath().path, "the file is in the cache folder")
    let again = Ask("/Internal/DCIM/a.jpg").answer()
    check(again == file && started() == ["thumb /Internal/DCIM/a.jpg"], "the second ask is answered from the cache: \(started())")
    let changed = Ask("/Internal/DCIM/a.jpg", modified: Date(timeIntervalSince1970: 1_700_000_100)).answer()
    check(changed != nil && changed != file, "a changed date is a new cache entry")
    let bigger = Ask("/Internal/DCIM/a.jpg", size: 101).answer()
    check(bigger != nil && bigger != file && bigger != changed, "a changed size is a new cache entry")
    c.close()
}

// Not a picture, or an empty file: the phone is not asked.
do {
    let c = try open()
    check(Ask("/Internal/notes.txt").answer() == nil, "a text file gets no thumbnail")
    check(Ask("/Internal/clip.mkv").answer() == nil, "a video the system cannot open gets none")
    check(Ask("/Internal/empty.jpg", size: 0).answer() == nil, "an empty file gets none")
    check(started().isEmpty, "none of them reached the phone: \(started())")
    c.close()
}

// "No thumbnail" is remembered in memory for the connection, never on disk.
do {
    let c = try open()
    let before = (try? FileManager.default.contentsOfDirectory(atPath: cacheDir.path))?.count ?? 0
    check(Ask("/Internal/none1.jpg").answer() == nil, "no thumbnail: nil")
    check(Ask("/Internal/none1.jpg").answer() == nil, "no thumbnail again: nil")
    check(started() == ["thumb /Internal/none1.jpg"], "the phone is asked once per connection: \(started())")
    check(((try? FileManager.default.contentsOfDirectory(atPath: cacheDir.path))?.count ?? 0) == before, "nothing is written for it")
    c.close()
    let c2 = try open()
    check(Ask("/Internal/none1.jpg").answer() == nil, "a new connection: nil")
    check(started() == ["thumb /Internal/none1.jpg"], "a new connection asks the phone again: \(started())")
    c2.close()
}

// A thumbnail does not count as use of the session (the idle close would never come).
do {
    let c = try open()
    let before = c.lastUse
    settle(0.05)
    _ = Ask("/Internal/use.jpg").answer()
    check(c.lastUse == before, "a thumbnail does not renew the session's last use")
    _ = try? c.list("/")
    check(c.lastUse > before, "a listing does")
    c.close()
}

// A row that scrolls away before its turn is never asked for; the newest goes first.
do {
    let c = try open()
    let listing = DispatchGroup()
    listing.enter()
    let go = URL(fileURLWithPath: logURL.path + ".go")
    try? FileManager.default.removeItem(at: go)
    DispatchQueue.global().async { _ = try? c.list("/gate"); listing.leave() }
    check(waitFor { started() == ["list /gate"] }, "the helper has the listing, which it holds")
    let a = Ask("/o/a.jpg"); settle(0.05)
    let b = Ask("/o/b.jpg"); settle(0.05)
    let cc = Ask("/o/c.jpg"); settle(0.05)
    let gone = Ask("/o/gone.jpg"); settle(0.05)
    gone.cancel()
    check(gone.answer() == nil, "a cancelled ask answers nil")
    try Data().write(to: go)
    listing.wait()
    _ = a.answer(); _ = b.answer(); _ = cc.answer()
    let log = started()
    check(!log.contains("thumb /o/gone.jpg"), "a cancelled thumbnail never reaches the phone: \(log)")
    let ib = log.firstIndex(of: "thumb /o/b.jpg"), ic = log.firstIndex(of: "thumb /o/c.jpg")
    check(ib != nil && ic != nil && ic! < ib!, "the newer row goes before the older: \(log)")
    c.close()
}

// A copy for the phone stops thumbnails; they go on when it is done.
do {
    let c = try open()
    MTPThumbs.setCopying(["SER"])
    let ask = Ask("/o/held.jpg")
    settle(0.5)
    check(started().isEmpty, "no thumbnail while a copy runs")
    MTPThumbs.setCopying([])
    check(contents(ask.answer()) == "jpeg of /o/held.jpg", "it is fetched when the copy is done")
    c.close()
}

// A failed row asks again by itself, at most twice per file; three failures in a row stop the lane.
do {
    let c = try open()
    check(Ask("/o/fail1.jpg").answer() == nil, "a failure: nil in the end")
    check(started() == ["thumb /o/fail1.jpg", "thumb /o/fail1.jpg"], "the row asked twice, no more: \(started())")
    check(Ask("/o/fail1.jpg").answer() == nil && started().count == 2, "a file that failed twice is left alone")
    // The third failure in a row (this one's first try) pauses the lane; what waits goes on after it.
    let bad = Ask("/o/fail2.jpg")
    check(waitFor { started().count == 3 }, "the third failure in a row reached the phone")
    let waiting = Ask("/o/fine1.jpg")
    let late = Ask("/o/fine3.jpg")
    settle(0.2)
    check(started().count == 3, "nothing more is sent during the pause: \(started())")
    check(contents(waiting.answer()) == "jpeg of /o/fine1.jpg", "a request that waited through the pause is answered after it")
    check(contents(late.answer()) == "jpeg of /o/fine3.jpg", "so is the one that came during it")
    check(bad.answer() == nil, "the failing file gives up after its two tries")
    check(started().filter { $0 == "thumb /o/fail2.jpg" }.count == 2, "fail2 was asked twice: \(started())")
    check(contents(Ask("/o/fine2.jpg").answer()) == "jpeg of /o/fine2.jpg", "thumbnails flow again")
    c.close()
}

// The second try after a failure does not come at once: it waits laterDelay.
do {
    let c = try open()
    MTPThumbs.laterDelay = .seconds(1)
    let ask = Ask("/o/fail4.jpg")
    check(waitFor { started().count == 1 }, "the first try reached the phone")
    check(started() == ["thumb /o/fail4.jpg"], "no second try right after a failure: \(started())")
    check(ask.answer() == nil && started().count == 2, "the second try comes after the delay: \(started())")
    MTPThumbs.laterDelay = .milliseconds(100)
    c.close()
}

// A file replaced during the connection is asked for again; the answer is kept by path, size, date.
do {
    let c = try open()
    check(Ask("/o/none2.jpg").answer() == nil, "no thumbnail")
    check(Ask("/o/none2.jpg", size: 200).answer() == nil, "a replaced file: asked again")
    check(started() == ["thumb /o/none2.jpg", "thumb /o/none2.jpg"], "the phone saw both: \(started())")
    c.close()
}

// Cancelling rows is the only way out of the queue: 200 visible rows all get theirs.
do {
    let c = try open()
    let asks = (0..<200).map { Ask("/many/p\($0).jpg") }
    let answers = asks.map { $0.answer() }
    check(answers.allSatisfy { $0 != nil }, "200 asks at once all get a thumbnail: \(answers.filter { $0 == nil }.count) missing")
    c.close()
}

// The phone pulled out during a pause: the queue empties at once.
do {
    let c = try open()
    MTPThumbs.pause = 30
    for i in 1...3 { _ = Ask("/u/fail\(i).jpg").answer() }
    let queued = (0..<5).map { Ask("/u/q\($0).jpg") }
    settle(0.3)
    c.close()
    let t0 = Date()
    check(queued.allSatisfy { $0.answer() == nil }, "queued asks are answered nil when the phone goes")
    check(Date().timeIntervalSince(t0) < 5, "and at once, not after the pause")
    MTPThumbs.pause = 0.6
}

// No session, no thumbnail: a closed phone is never reopened for one.
do {
    let c = try open()
    c.close()
    settle(0.1)
    check(Ask("/o/closed.jpg").answer() == nil, "a closed session gives nil")
    check(started().isEmpty || !started().contains("thumb /o/closed.jpg"), "and is not asked")
}

// MARK: Videos (BAM-101). The decoder is replaced by a function that reads the parts it wants
// from the reader, as the service would; the phone is the fake above.

let mib = 1 << 20
let smallJPEG = Data("small jpeg".utf8)
func ranges(_ path: String) -> [String] { started().filter { $0.hasPrefix("range \(path) ") } }
func cacheNames() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: cacheDir.path)) ?? []).sorted() }
func video(_ path: String, size: Int64 = 3_000_000) -> Ask { Ask(path, size: size) }

// A video with its index at the front: the first part, then a picture. Only the picture is kept.
do {
    PhoneThumbCache.removeAll()
    let c = try open()
    let got = Box<Int>(0)
    MTPThumbs.videoFrame = { reader, name in
        got.set(reader.read(offset: 0, length: 4 * mib)?.count ?? -1)
        return name == "a.mp4" ? smallJPEG : nil
    }
    let file = video("/v/a.mp4").answer()
    check(contents(file) == "small jpeg", "the cache holds the finished picture")
    check(got.get() == mib, "a longer ask is cut to one part (\(got.get()))")
    check(ranges("/v/a.mp4") == ["range /v/a.mp4 0 1048576"], "one request went to the phone: \(ranges("/v/a.mp4"))")
    check(cacheNames().count == 1, "nothing of the video is in the cache folder: \(cacheNames())")
    check(video("/v/a.mp4").answer() == file && ranges("/v/a.mp4").count == 1, "the second ask is answered from the cache")
    c.close()
}

// The index at the end, the end of the file, and the places outside it.
do {
    let c = try open()
    let seen = Box<[Int]>([])
    MTPThumbs.videoFrame = { reader, _ in
        let size: Int64 = 3_000_000
        let tail = reader.read(offset: size - 500_000, length: mib)
        let past = reader.read(offset: size, length: 100)
        let farPast = reader.read(offset: size + 5000, length: 100)
        let negative = reader.read(offset: -1, length: 100)
        let zero = reader.read(offset: 0, length: 0)
        let last = reader.read(offset: size - 1, length: 4096)
        let head = reader.read(offset: 0, length: 64)
        seen.set([tail?.count ?? -1, past?.count ?? -1, farPast?.count ?? -1, negative?.count ?? -1, zero?.count ?? -1,
                  last?.count ?? -1, head?.count ?? -1])
        return smallJPEG
    }
    _ = video("/v/end.mp4").answer()
    check(seen.get() == [500_000, 0, 0, -1, -1, 1, 64], "tail cut to the file, nothing past the end, last byte alone: \(seen.get())")
    check(ranges("/v/end.mp4") == ["range /v/end.mp4 2500000 500000", "range /v/end.mp4 2999999 1", "range /v/end.mp4 0 64"],
          "the phone was never asked for anything outside the file: \(ranges("/v/end.mp4"))")
    c.close()
}

// A phone that sends less than asked: the reader reports what came.
do {
    let c = try open()
    let n = Box<Int>(0)
    MTPThumbs.videoFrame = { reader, _ in n.set(reader.read(offset: 0, length: mib)?.count ?? -1); return smallJPEG }
    _ = video("/v/short.mp4").answer()
    check(n.get() == mib / 2, "a short answer is passed on as it is (\(n.get()))")
    c.close()
}

// The byte limit of one video: then it keeps its icon, and is not asked for again on this connection.
do {
    PhoneThumbCache.removeAll()
    let c = try open()
    let total = Box<Int>(0)
    MTPThumbs.videoFrame = { reader, _ in
        var at: Int64 = 0
        while let d = reader.read(offset: at, length: mib) { at += Int64(d.count); total.set(Int(at)) }
        return nil
    }
    let size: Int64 = 100 << 20
    check(video("/v/big.mp4", size: size).answer() == nil, "a video over the byte limit gets no picture")
    check(total.get() == RangedMedia.maxBytes, "it was read up to the limit and not a byte more (\(total.get()))")
    check(ranges("/v/big.mp4").count == RangedMedia.maxBytes / mib, "in parts of one MiB: \(ranges("/v/big.mp4").count) requests")
    let before = started().count
    check(video("/v/big.mp4", size: size).answer() == nil && started().count == before, "and is not asked for again")
    check(cacheNames().isEmpty, "nothing was written to the cache")
    // The lane is not paused for it.
    MTPThumbs.videoFrame = { _, _ in smallJPEG }
    check(video("/v/after-big.mp4").answer() != nil, "other videos go on at once")
    c.close()
}

// The time limit: the phone's own time counts, not the waiting.
do {
    let c = try open()
    MTPThumbs.videoFrame = { reader, _ in
        var at: Int64 = 0
        while let d = reader.read(offset: at, length: mib) { at += Int64(d.count) }
        return nil
    }
    check(video("/v/big-slowphone.mp4", size: 100 << 20).answer() == nil, "a slow phone: no picture")
    let n = ranges("/v/big-slowphone.mp4").count
    check(n == Int(RangedMedia.phoneSeconds * 1000 / 5000), "it stopped after \(RangedMedia.phoneSeconds) s of the phone's time: \(n) requests")
    c.close()
}

// A phone without partial reads (or without 64 bit offsets): the icon stays, no pause, asked once.
do {
    let c = try open()
    MTPThumbs.videoFrame = { reader, _ in reader.read(offset: 0, length: mib) == nil ? nil : smallJPEG }
    check(video("/v/nopartial.mp4").answer() == nil, "no partial reads: no picture")
    check(video("/v/nopartial.mp4").answer() == nil && ranges("/v/nopartial.mp4").count == 1, "and the phone is not asked again")
    check(contents(Ask("/o/after-nopartial.jpg").answer()) == "jpeg of /o/after-nopartial.jpg", "the lane goes on")
    c.close()
}

// A row that scrolls away in the middle of a video: the reading stops.
do {
    let c = try open()
    MTPThumbs.videoFrame = { reader, _ in
        var at: Int64 = 0
        while let d = reader.read(offset: at, length: mib) { at += Int64(d.count) }
        return nil
    }
    let ask = video("/v/pace-big.mp4", size: 100 << 20)
    check(waitFor { ranges("/v/pace-big.mp4").count >= 3 }, "the video is being read")
    ask.cancel()
    check(ask.answer() == nil, "a cancelled ask answers nil")
    // A read already under way may still land after the cancel: wait until the count stays put.
    let n = settled { ranges("/v/pace-big.mp4").count }
    check(n > 0 && n < 30, "the reading stopped with the row: \(n) requests")
    c.close()
}

// Parts are requests of their own: a listing the user asked for goes between them.
do {
    let c = try open()
    MTPThumbs.videoFrame = { reader, _ in
        var at: Int64 = 0
        for _ in 0..<12 { guard let d = reader.read(offset: at, length: mib) else { return nil }; at += Int64(d.count) }
        return smallJPEG
    }
    let ask = video("/v/pace-big2.mp4", size: 100 << 20)
    check(waitFor { ranges("/v/pace-big2.mp4").count >= 2 }, "the video is being read")
    DispatchQueue.global().async { _ = try? c.list("/slowlist") }
    check(ask.answer() != nil, "the video gets its picture")
    let log = started()
    let first = log.firstIndex { $0.hasPrefix("range /v/pace-big2.mp4") }
    let last = log.lastIndex { $0.hasPrefix("range /v/pace-big2.mp4") }
    let list = log.firstIndex(of: "list /slowlist")
    check(first != nil && last != nil && list != nil && first! < list! && list! < last!, "the listing went between the parts: \(log)")
    c.close()
}

// A copy for the phone holds the parts too, and they go on when it is done.
do {
    let c = try open()
    MTPThumbs.videoFrame = { reader, _ in reader.read(offset: 0, length: mib) == nil ? nil : smallJPEG }
    MTPThumbs.setCopying(["SER"])
    let ask = video("/v/held.mp4")
    settle(0.5)
    check(ranges("/v/held.mp4").isEmpty, "no part is read while a copy runs")
    MTPThumbs.setCopying([])
    check(ask.answer() != nil && ranges("/v/held.mp4").count == 1, "it goes on when the copy is done")
    c.close()
}

// The decoder gives up while a part waits behind a copy: the video is not at fault. The row asks
// again after a pause, not before the copy is done, and the try is not counted.
do {
    let c = try open()
    let first = Box<Bool>(true)
    MTPThumbs.videoFrame = { reader, _ in
        if first.get() {
            first.set(false)
            DispatchQueue.global().async { _ = reader.read(offset: 0, length: mib) }
            Thread.sleep(forTimeInterval: 0.3)
            return nil
        }
        return smallJPEG
    }
    MTPThumbs.setCopying(["SER"])
    let ask = video("/v/later.mp4")
    settle(0.8)
    check(ranges("/v/later.mp4").isEmpty, "nothing is sent while the copy runs, nor in a tight loop: \(ranges("/v/later.mp4"))")
    MTPThumbs.setCopying([])
    check(contents(ask.answer()) == "small jpeg", "the same ask gets its picture once the copy is done")
    check(ranges("/v/later.mp4").isEmpty, "the part that waited was dropped, not sent late: \(ranges("/v/later.mp4"))")
    c.close()
}

// The phone goes away: while a copy holds the channel, while a part is asked, and for good.
do {
    let c = try open()
    MTPThumbs.videoFrame = { reader, _ in reader.read(offset: 0, length: mib) == nil ? nil : smallJPEG }
    MTPThumbs.setCopying(["SER"])
    let ask = video("/v/unplugged.mp4")
    settle(0.3)
    c.close()
    let t0 = Date()
    check(ask.answer() == nil && Date().timeIntervalSince(t0) < 5, "a phone unplugged during a copy does not leave the video waiting")
    MTPThumbs.setCopying([])
    let c2 = try open()
    check(video("/v/gone.mp4").answer() == nil, "a phone that goes while a part is asked: no picture")
    check(!c2.isAlive, "the session ended")
    c2.close()
}

// A video the decoder cannot take a frame from: the icon stays and the phone is not asked again.
do {
    let c = try open()
    MTPThumbs.videoFrame = { reader, _ in _ = reader.read(offset: 0, length: 100); return nil }
    check(video("/v/nocodec.mp4").answer() == nil, "no frame: no picture")
    check(video("/v/nocodec.mp4").answer() == nil && ranges("/v/nocodec.mp4").count == 1, "and it is not tried again")
    c.close()
}

// The cache keeps to its limit, oldest files first.
do {
    PhoneThumbCache.removeAll()
    for i in 0..<5 {
        let f = cacheDir.appendingPathComponent("f\(i).thumb")
        try Data(count: 1000).write(to: f)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: Double(i - 10))], ofItemAtPath: f.path)
    }
    check(PhoneThumbCache.totalBytes() == 5000, "the cache counts its bytes")
    PhoneThumbCache.trim(to: 2500)
    let left = ((try? FileManager.default.contentsOfDirectory(atPath: cacheDir.path)) ?? []).sorted()
    check(left == ["f3.thumb", "f4.thumb"], "the oldest files go first: \(left)")
    PhoneThumbCache.removeAll()
    check(PhoneThumbCache.totalBytes() == 0, "Settings can delete them all")
}

// A full cache: a new picture goes in, the oldest go out, the new one stays; Settings' delete
// leaves a fetch in progress alone.
do {
    PhoneThumbCache.removeAll()
    for i in 0..<4 {
        let f = cacheDir.appendingPathComponent("old\(i).thumb")
        try Data(count: 1000).write(to: f)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: Double(i - 100))], ofItemAtPath: f.path)
    }
    let c = try open()
    let fresh = Ask("/full/new.jpg").answer()
    check(fresh != nil, "a picture is stored in a full cache")
    PhoneThumbCache.trim(to: 1500)
    let left = cacheNames()
    check(fresh.map { left.contains($0.lastPathComponent) } == true, "the new picture survives the trim: \(left)")
    check(!left.contains("old0.thumb") && !left.contains("old1.thumb"), "the oldest went: \(left)")
    let tmp = PhoneThumbCache.temporary()
    try Data(count: 10).write(to: tmp)
    PhoneThumbCache.removeAll()
    check(FileManager.default.fileExists(atPath: tmp.path), "a fetch in progress keeps its temporary file")
    check(cacheNames() == [tmp.lastPathComponent], "everything else is deleted: \(cacheNames())")
    try? FileManager.default.removeItem(at: tmp)
    c.close()
}

// A second ask for a file another ask has fetched meanwhile is answered from the cache.
do {
    let c = try open()
    let a = Ask("/dup/a.jpg", size: 100), b = Ask("/dup/a.jpg", size: 100)
    _ = a.answer(); _ = b.answer()
    check(started().filter { $0 == "thumb /dup/a.jpg" }.count == 1, "the phone sent it once: \(started())")
    c.close()
}

print(failures == 0 ? "all MTP thumbnail queue tests passed" : "\(failures) MTP thumbnail queue test(s) FAILED")
exit(failures == 0 ? 0 : 1)
