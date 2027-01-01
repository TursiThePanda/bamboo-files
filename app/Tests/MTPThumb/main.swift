import Foundation

// Run with scripts/test.sh. Compiled with MTPClient.swift and the remote-client sources; the
// phone is a shell script that speaks mtp-session's protocol and logs the order of requests.

nonisolated(unsafe) var failures = 0   // checks run on the main thread only
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

signal(SIGPIPE, SIG_IGN)
guard CommandLine.arguments.count > 1 else { print("usage: mtp-thumb-tests <scratch folder>"); exit(1) }
let root = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("mtp-thumb-\(getpid())")
try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
atexit { try? FileManager.default.removeItem(at: root) }   // also runs at exit(); a defer does not

let logURL = root.appendingPathComponent("log")
let script = root.appendingPathComponent("fake-mtp-session")
let source = """
#!/bin/zsh
log=$1
: > $log
print "ready\\tFake\\tSER"
while IFS=$'\\t' read -r op a b c d; do
  print "$op $a" >> $log
  case $op in
    list) [[ $a == /unsafe* ]] && { print "e\\t../evil\\tf\\t1\\t1"; print "e\\ta/b\\tf\\t1\\t1"; print "e\\tfine\\tf\\t1\\t1"; print ok; continue }
      while [[ $a == /gate* && ! -e $log.go ]]; do sleep 0.02; done; sleep 0.3; print "e\\tx\\tf\\t1\\t1"; print ok ;;
    rm) while [[ $a == /gate* && ! -e $log.go ]]; do sleep 0.02; done; print ok ;;
    rmdir) [[ $a == /full* ]] && print "err\\tnotempty\\t$a" || print ok ;;
    stat) print "e\\tx\\tf\\t1\\t1"; print ok ;;
    thumb)
      case $a in
        *none*) print "err\\tnothumb\\tThe phone has no thumbnail for this file." ;;
        *gone*) print "err\\tgone\\tThe phone is no longer connected."; exit 3 ;;
        *die*) exit 1 ;;
        *huge*) print -n abc > $b; print "t\\t5000000\\t7"; print ok ;;
        *fail*) print "err\tio\tThe phone did not send the thumbnail." ;;
        *hang*) print $$ > $log.pid; sleep 60 ;;
        *) print -n abc > $b; print "t\\t3\\t7"; print ok ;;
      esac ;;
    range)
      case $a in
        *nopartial*) print "err\tnooffset64\tThe phone cannot read past 4 GiB." ;;
        *over*) print "t\t99999999\t1"; print ok ;;
        *) head -c $c /dev/zero > $d; print "t\t$c\t5"; print ok ;;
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
func waitFor(_ what: () -> Bool) -> Bool {
    for _ in 0..<500 { if what() { return true }; Thread.sleep(forTimeInterval: 0.01) }
    return false
}
func settle(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

final class Box<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    init(_ v: T) { value = v }
    func get() -> T { lock.withLock { value } }
    func set(_ v: T) { lock.withLock { value = v } }
}

// A thumbnail arrives as the phone's bytes in the file Bamboo named.
do {
    let c = try makeClient()
    let out = root.appendingPathComponent("a.jpg")
    let t = try c.thumbnail("/Internal/DCIM/a.jpg", to: out)
    check(t == MTPThumbnail(bytes: 3, milliseconds: 7), "a thumbnail is reported with its size and the phone's time")
    check((try? Data(contentsOf: out)) == Data("abc".utf8), "the file holds the phone's bytes")
    c.close()
}

// A file without a thumbnail is no error and leaves the session usable.
do {
    let c = try makeClient()
    let out = root.appendingPathComponent("none.jpg")
    try Data("old".utf8).write(to: out)
    let t = try c.thumbnail("/Internal/none.jpg", to: out)
    check(t == nil, "a missing thumbnail is nil")
    check(!FileManager.default.fileExists(atPath: out.path), "nothing is left in the file")
    check(c.isAlive, "a missing thumbnail does not end the session")
    check((try? c.list("/")) != nil, "the session still answers a listing")
    c.close()
}

// A thumbnail over 4 MiB is refused, and its file removed, as if the phone had none (BAM-110).
do {
    let c = try makeClient()
    let out = root.appendingPathComponent("huge.jpg")
    let t = try c.thumbnail("/Internal/huge.jpg", to: out)
    check(t == nil, "a thumbnail over the limit is nil")
    check(!FileManager.default.fileExists(atPath: out.path), "nothing is left of it")
    check(c.isAlive, "the session goes on")
    c.close()
}

// A phone's names that would leave the folder are left out of a listing (BAM-110).
do {
    let c = try makeClient()
    let names = try c.list("/unsafe").map(\.name)
    check(names == ["fine"], "unsafe names are dropped: \(names)")
    c.close()
}

// What the user asked for goes before a thumbnail, even one that asked first.
do {
    let c = try makeClient()
    let go = URL(fileURLWithPath: logURL.path + ".go")
    try? FileManager.default.removeItem(at: go)
    let done = DispatchGroup()
    done.enter()
    DispatchQueue.global().async { _ = try? c.list("/gate"); done.leave() }
    check(waitFor { started() == ["list /gate"] }, "the helper has the listing, which it holds")
    check(c.isBusy, "a running listing makes the session busy")
    done.enter()
    DispatchQueue.global().async { _ = try? c.thumbnail("/t.jpg", to: root.appendingPathComponent("t.jpg")); done.leave() }
    check(waitFor { c.waitingRequests.background == 1 }, "the thumbnail waits")
    check(c.waitingRequests.foreground == 0, "nothing else waits yet")
    done.enter()
    DispatchQueue.global().async { _ = try? c.stat("/s"); done.leave() }
    check(waitFor { c.waitingRequests.foreground == 1 }, "the stat waits")
    try Data().write(to: go)
    done.wait()
    check(started() == ["list /gate", "stat /s", "thumb /t.jpg"], "a waiting stat goes before a waiting thumbnail: \(started())")
    check(!c.isBusy, "an idle session is not busy")
    c.close()
}

// A listing whose tab went elsewhere gives up its place in the line at once (#8).
do {
    let c = try makeClient()
    let go = URL(fileURLWithPath: logURL.path + ".go")
    try? FileManager.default.removeItem(at: go)
    let done = DispatchGroup()
    done.enter()
    DispatchQueue.global().async { _ = try? c.list("/gate"); done.leave() }
    check(waitFor { started() == ["list /gate"] }, "the helper has the listing, which it holds")
    let left = Box(false), threw = Box(false), waited = DispatchGroup()
    waited.enter()
    DispatchQueue.global().async {
        do { _ = try c.list("/old", cancelled: { left.get() }) } catch { threw.set(error is CancellationError) }
        waited.leave()
    }
    check(waitFor { c.waitingRequests.foreground == 1 }, "the second listing waits")
    left.set(true)
    check(waited.wait(timeout: .now() + 2) == .success && threw.get(), "a cancelled listing ends while the first one still runs")
    check(c.waitingRequests.foreground == 0, "and nothing of it is left in the line")
    try Data().write(to: go)
    done.wait()
    _ = try c.stat("/s")
    check(started() == ["list /gate", "stat /s"], "it never reached the phone, and the next request does: \(started())")
    c.close()
}

// A thumbnail, waiting or running, does not make the session busy (it would hold the phone
// against Droidmount); a request the user asked for does, so the idle close leaves it alone.
do {
    let c = try makeClient()
    let hold = Box(true)
    let done = DispatchGroup()
    done.enter()
    DispatchQueue.global().async { _ = try? c.thumbnail("/b.jpg", to: root.appendingPathComponent("b.jpg"), holdWhile: { hold.get() }); done.leave() }
    check(waitFor { c.waitingRequests.background == 1 }, "the thumbnail waits")
    check(!c.isBusy, "a waiting thumbnail does not make the session busy")
    hold.set(false)
    done.wait()
    check(!c.isBusy, "nor does a finished one")
    c.close()
}

// A request that shows no sign of life for stuckAfter no longer holds the session against the
// idle close and Droidmount; one that does (any request just started) still does.
do {
    let c = try makeClient()
    let go = URL(fileURLWithPath: logURL.path + ".go")
    try? FileManager.default.removeItem(at: go)
    MTPClient.stuckAfter = 0.4
    let done = DispatchGroup()
    done.enter()
    DispatchQueue.global().async { _ = try? c.list("/gate"); done.leave() }
    check(waitFor { started() == ["list /gate"] }, "the helper has the listing, which it holds")
    check(c.isBusy, "a request that just started is busy")
    settle(0.6)
    check(!c.isBusy, "a listing without a sign of life for a while is not")
    try Data().write(to: go)
    done.wait()
    MTPClient.stuckAfter = 300
    c.close()
}

// A silent request that changes something holds the session, however long, and the tick keeps it.
do {
    let c = try makeClient()
    let go = URL(fileURLWithPath: logURL.path + ".go")
    try? FileManager.default.removeItem(at: go)
    MTPClient.stuckAfter = 0.4
    let done = DispatchGroup()
    done.enter()
    DispatchQueue.global().async { _ = try? c.removeRecursively("/gate/x"); done.leave() }
    check(waitFor { started() == ["rm /gate/x"] }, "the helper has the delete, which it holds")
    settle(0.6)
    check(c.isBusy, "a silent delete longer than stuckAfter still holds the session")
    check(!MTPClient.closesSession(plugged: true, busy: c.isBusy, yield: true, idle: false, shown: false),
          "the tick does not close it to yield to a mounter")
    check(!MTPClient.closesSession(plugged: true, busy: c.isBusy, yield: false, idle: true, shown: false),
          "nor when idle and not shown")
    check(MTPClient.closesSession(plugged: false, busy: c.isBusy, yield: false, idle: false, shown: true),
          "but an unplugged phone ends it")
    // A listing waiting behind the delete changes nothing.
    done.enter()
    DispatchQueue.global().async { _ = try? c.list("/after"); done.leave() }
    check(waitFor { c.waitingRequests.foreground == 1 }, "a listing waits behind the delete")
    settle(0.6)
    check(c.isBusy, "a running delete with a listing waiting: still busy")
    try Data().write(to: go)
    done.wait()
    check(started() == ["rm /gate/x", "list /after"], "both ran: \(started())")
    settle(0.6)
    check(!c.isBusy, "idle again")
    MTPClient.stuckAfter = 300
    c.close()
}

// A hung listing with a delete behind it that has not started: the session may be closed.
do {
    let c = try makeClient()
    let go = URL(fileURLWithPath: logURL.path + ".go")
    try? FileManager.default.removeItem(at: go)
    MTPClient.stuckAfter = 0.4
    let done = DispatchGroup()
    done.enter()
    DispatchQueue.global().async { _ = try? c.list("/gate"); done.leave() }
    check(waitFor { started() == ["list /gate"] }, "the helper has the listing, which it holds")
    done.enter()
    DispatchQueue.global().async { _ = try? c.removeRecursively("/gone"); done.leave() }
    check(waitFor { c.waitingRequests.foreground == 1 }, "the delete waits")
    settle(0.6)
    check(!c.isBusy, "a hung listing with a delete waiting that has not started is not busy")
    check(MTPClient.closesSession(plugged: true, busy: c.isBusy, yield: true, idle: false, shown: true),
          "the tick may close it to yield")
    check(MTPClient.closesSession(plugged: true, busy: c.isBusy, yield: false, idle: true, shown: false),
          "and when idle and not shown")
    try Data().write(to: go)
    done.wait()
    MTPClient.stuckAfter = 300
    c.close()
}

check(MTPClient.isReadOnly("list") && MTPClient.isReadOnly("stat") && MTPClient.isReadOnly("storages"), "reads may be cut off")
check(!["rm", "rmdir", "mv", "mkdir", "touch", "put", "get", "frobnicate"].contains(where: MTPClient.isReadOnly), "everything else holds, unknown kinds too")

// Removing a folder that should be empty is one request; the helper decides, and a full one stays (#120).
do {
    let c = try makeClient()
    try c.removeEmptyDirectory("/empty")
    check(started() == ["rmdir /empty"], "one request, no list and no rm: \(started())")
    var said = ""
    do { try c.removeEmptyDirectory("/full") } catch { said = error.localizedDescription }
    check(said == "The folder is not empty.", "a full folder: \(said)")
    check(started() == ["rmdir /empty", "rmdir /full"], "and nothing else is sent: \(started())")
    c.close()
}

// A thumbnail whose row has scrolled away is dropped before it reaches the phone.
do {
    let c = try makeClient()
    let done = DispatchGroup()
    done.enter()
    let go = URL(fileURLWithPath: logURL.path + ".go")
    try? FileManager.default.removeItem(at: go)
    DispatchQueue.global().async { _ = try? c.list("/gate"); done.leave() }
    check(waitFor { started() == ["list /gate"] }, "the helper has the listing, which it holds")
    let cancelled = Box(false)
    let outcome = Box("")
    done.enter()
    DispatchQueue.global().async {
        do { _ = try c.thumbnail("/t.jpg", to: root.appendingPathComponent("c.jpg"), cancelled: { cancelled.get() }); outcome.set("sent") }
        catch is CancellationError { outcome.set("cancelled") } catch { outcome.set("error") }
        done.leave()
    }
    check(waitFor { c.waitingRequests.background == 1 }, "the thumbnail waits behind the listing")
    cancelled.set(true)
    try Data().write(to: go)
    done.wait()
    check(outcome.get() == "cancelled", "a cancelled thumbnail throws CancellationError")
    check(started() == ["list /gate"], "a cancelled thumbnail never reaches the phone: \(started())")
    c.close()
}

// While `holdWhile` says so (a copy is queued for this phone), no thumbnail is asked for.
do {
    let c = try makeClient()
    let hold = Box(true)
    let done = DispatchGroup()
    done.enter()
    DispatchQueue.global().async { _ = try? c.thumbnail("/h.jpg", to: root.appendingPathComponent("h.jpg"), holdWhile: { hold.get() }); done.leave() }
    settle(0.3)
    check(started().isEmpty, "a held thumbnail is not sent")
    hold.set(false)
    done.wait()
    check(started() == ["thumb /h.jpg"], "a released thumbnail is sent")
    c.close()
}

// The phone vanishes: the error says so and the session is over.
do {
    let c = try makeClient()
    var message = ""
    do { _ = try c.thumbnail("/gone.jpg", to: root.appendingPathComponent("g.jpg")) }
    catch let e as RemoteError { if case .connection(let m) = e { message = m } } catch {}
    check(!message.isEmpty, "a vanished phone is a connection error")
    check(!c.isAlive, "a vanished phone ends the session")
    var again = false
    do { _ = try c.thumbnail("/t.jpg", to: root.appendingPathComponent("g2.jpg")) } catch { again = true }
    check(again, "an ended session refuses a thumbnail")
}

// Any answer but "no thumbnail" is an error, never nil, and the channel is free afterwards.
do {
    let c = try makeClient()
    var threw = false
    var result: MTPThumbnail?
    do { result = try c.thumbnail("/fail.jpg", to: root.appendingPathComponent("f.jpg")) } catch { threw = true }
    check(threw && result == nil, "a failed thumbnail throws instead of answering nil")
    check(c.isAlive, "a failed thumbnail does not end the session")
    let again = try? c.thumbnail("/t.jpg", to: root.appendingPathComponent("f2.jpg"))
    check(again != nil, "the channel is free after an error")
    c.close()
}

// close() returns at once while the helper hangs, and the helper is killed soon after.
do {
    let c = try makeClient()
    let done = DispatchGroup()
    done.enter()
    DispatchQueue.global().async { _ = try? c.thumbnail("/hang.jpg", to: root.appendingPathComponent("h2.jpg")); done.leave() }
    func helperPid() -> pid_t {
        pid_t((try? String(contentsOf: URL(fileURLWithPath: logURL.path + ".pid"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
    }
    _ = waitFor { helperPid() > 0 }
    let pid = helperPid()
    check(pid > 0, "the hanging helper reported its pid")
    let t0 = Date()
    c.close()
    check(Date().timeIntervalSince(t0) < 0.5, "close() returns at once while the helper hangs")
    check(!c.isAlive, "a closed session is not alive")
    var gone = false
    for _ in 0..<(Int(MTPClient.closeGrace) + 4) * 10 where !gone {
        settle(0.1)
        gone = pid > 0 && kill(pid, 0) != 0
    }
    check(gone, "a hanging helper is terminated within a few seconds of close()")
    done.wait()
}

// BAM-101: a part of a file arrives in the file Bamboo named, with the bytes the helper reports.
do {
    let c = try makeClient()
    let out = root.appendingPathComponent("part.bin")
    let t = try c.range("/v/a.mp4", offset: 4_294_967_296, length: 100, to: out)
    check(t == MTPThumbnail(bytes: 100, milliseconds: 5), "a part is reported with its size and the phone's time")
    check((try? Data(contentsOf: out))?.count == 100, "the file holds the part")
    check(started().last == "range /v/a.mp4", "it went to the phone as a range request: \(started())")
    // A phone without 64 bit offsets: its own error, the session is fine.
    var noPartial = false
    do { _ = try c.range("/v/nopartial.mp4", offset: 5_000_000_000, length: 100, to: out) } catch is MTPNoPartial { noPartial = true }
    check(noPartial, "nooffset64 is MTPNoPartial")
    check(c.isAlive && (try? c.list("/")) != nil, "and the session goes on")
    // More bytes than asked is not believed.
    var bad = false
    do { _ = try c.range("/v/over.mp4", offset: 0, length: 100, to: out) } catch { bad = true }
    check(bad, "a helper that reports more than was asked is an error")
    var invalid = false
    do { _ = try c.range("/v/a.mp4", offset: -1, length: 100, to: out) } catch { invalid = true }
    do { _ = try c.range("/v/a.mp4", offset: 0, length: 0, to: out) } catch { invalid = invalid && true }
    check(invalid, "a negative offset or an empty ask never goes out")
    check(started().filter { $0.hasPrefix("range") }.count == 3, "only the three good asks reached the helper: \(started())")
    // It waits behind what the user asked for, like a thumbnail.
    let gate = DispatchGroup()
    let go = URL(fileURLWithPath: logURL.path + ".go")
    try? FileManager.default.removeItem(at: go)
    gate.enter()
    DispatchQueue.global().async { _ = try? c.list("/gate"); gate.leave() }
    check(waitFor { started().last == "list /gate" }, "the helper holds a listing")
    gate.enter()
    DispatchQueue.global().async { _ = try? c.range("/v/w.mp4", offset: 0, length: 10, to: root.appendingPathComponent("w.bin")); gate.leave() }
    check(waitFor { c.waitingRequests.background == 1 }, "a part waits in the background")
    try Data().write(to: go)
    gate.wait()
    c.close()
}

// The helper dies without an answer.
do {
    let c = try makeClient()
    var failed = false
    do { _ = try c.thumbnail("/die.jpg", to: root.appendingPathComponent("d.jpg")) } catch { failed = true }
    check(failed && !c.isAlive, "a helper that dies mid-request ends the session")
}

print(failures == 0 ? "all MTP thumbnail tests passed" : "\(failures) MTP thumbnail test(s) FAILED")
exit(failures == 0 ? 0 : 1)
