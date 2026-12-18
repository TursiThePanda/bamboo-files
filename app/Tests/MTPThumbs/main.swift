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
defer { try? FileManager.default.removeItem(at: root) }

let cacheDir = root.appendingPathComponent("cache")
PhoneThumbCache.use(directory: cacheDir)
PhoneThumbCache.ensureDirectory()
MTPThumbs.delay = .milliseconds(30)
MTPThumbs.pause = 0.6

let logURL = root.appendingPathComponent("log")
let script = root.appendingPathComponent("fake-mtp-session")
let source = """
#!/bin/zsh
log=$1
: > $log
print "ready\\tFake\\tSER"
while IFS=$'\\t' read -r op a b; do
  print "$op $a" >> $log
  case $op in
    list) sleep 0.8; print "e\\tx\\tf\\t1\\t1"; print ok ;;
    thumb)
      case $a in
        *none*) print "err\\tnothumb\\tThe phone has no thumbnail for this file." ;;
        *fail*) print "err\\tio\\tThe phone did not send the thumbnail." ;;
        *) print -n "jpeg of $a" > $b; print "t\\t12\\t7"; print ok ;;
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
    check(Ask("/Internal/clip.mp4").answer() == nil, "a video gets none yet")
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
    DispatchQueue.global().async { _ = try? c.list("/slow"); listing.leave() }
    settle(0.1)
    let a = Ask("/o/a.jpg"); settle(0.05)
    let b = Ask("/o/b.jpg"); settle(0.05)
    let cc = Ask("/o/c.jpg"); settle(0.05)
    let gone = Ask("/o/gone.jpg"); settle(0.05)
    gone.cancel()
    check(gone.answer() == nil, "a cancelled ask answers nil")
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

// Three failures in a row stop the lane for a while; a file that failed twice is left alone.
do {
    let c = try open()
    check(Ask("/o/fail1.jpg").answer() == nil, "a failure: nil")
    check(Ask("/o/fail2.jpg").answer() == nil, "a second failure: nil")
    check(Ask("/o/fail3.jpg").answer() == nil, "a third failure: nil")
    check(started().count == 3, "three requests went out: \(started())")
    let waiting = Ask("/o/fine1.jpg")
    let late = Ask("/o/fine3.jpg")
    settle(0.3)
    check(started().count == 3, "nothing is sent during the pause: \(started())")
    check(contents(waiting.answer()) == "jpeg of /o/fine1.jpg", "a request that waited through the pause is answered after it")
    check(contents(late.answer()) == "jpeg of /o/fine3.jpg", "so is the one that came during it")
    check(contents(Ask("/o/fine2.jpg").answer()) == "jpeg of /o/fine2.jpg", "thumbnails flow again")
    check(Ask("/o/fail1.jpg").answer() == nil, "a file that failed once may be tried again")
    check(Ask("/o/fail1.jpg").answer() == nil, "and is left alone after the second failure")
    let n = started().filter { $0 == "thumb /o/fail1.jpg" }.count
    check(n == 2, "it was asked twice, not forever: \(n)")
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

print(failures == 0 ? "all MTP thumbnail queue tests passed" : "\(failures) MTP thumbnail queue test(s) FAILED")
exit(failures == 0 ? 0 : 1)
