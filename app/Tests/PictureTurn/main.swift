import Foundation

// Run with scripts/test.sh. Compiled together with app/Sources/PictureTurn.swift only: what the decoder
// service writes is played by the closures here, also a service that lies (#124).

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}
func noise(_ count: Int, _ seed: UInt64) -> Data {
    var x = seed, d = Data(count: count)
    d.withUnsafeMutableBytes { p in for i in 0..<count { x = x &* 6364136223846793005 &+ 1442695040888963407; p[i] = UInt8(truncatingIfNeeded: x >> 33) } }
    return d
}
let dir = FileManager.default.temporaryDirectory.appendingPathComponent("picture-turn-\(getpid())")
func stop(_ why: String) -> Never { print("FAIL \(why)"); exit(1) }
func need<T>(_ what: String, _ work: () throws -> T) -> T { do { return try work() } catch { stop("\(what): \(error)") } }
need("test folder") { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
func put(_ name: String, _ data: Data) -> URL { let u = dir.appendingPathComponent(name); need(name) { try data.write(to: u) }; return u }
func read(_ url: URL) -> Data? { try? Data(contentsOf: url) }
/// The original made again through a file, as Undo does it.
func again(_ original: Data, _ turned: Data) -> (Data?, Int) {
    guard let back = OriginalPicture(original: original, turned: turned) else { return (nil, -1) }
    let out = put("again", Data())
    let ok = need("again") { let h = try FileHandle(forWritingTo: out); defer { try? h.close() }; return try back.write(from: turned, to: h) }
    return (ok ? read(out) : nil, back.keptBytes)
}

let picture = noise(5_000_000, 1)
var one = picture; one[49] = ~one[49]
var r = again(picture, one)
check(r.0 == picture && r.1 <= 256, "JPEG: one byte changed (\(r.1) bytes kept)")
r = again(picture, picture.prefix(23) + noise(185, 2) + picture.dropFirst(94))
check(r.0 == picture && r.1 <= 256, "JPEG: a piece at the head replaced by a longer one (\(r.1) kept)")
r = again(picture, picture.prefix(35) + picture.dropFirst(700))
check(r.0 == picture && r.1 <= 1024, "PNG: a piece at the head taken out (\(r.1) kept)")
r = again(picture, noise(2_560, 3) + picture.dropFirst(8).dropLast(4_000) + noise(6_000, 4))
check(r.0 == picture && r.1 <= 4_400, "TIFF: the pixels moved as a whole, the rest new (\(r.1) kept)")
r = again(picture, picture.prefix(500) + noise(300_000, 5) + picture.dropFirst(350_500))
check(r.0 == picture && r.1 <= 350_256, "PSD: much metadata written anew (\(r.1) kept)")
let even = noise(900, 6) + Data(repeating: 255, count: 6_000_000) + noise(3_000, 7)
r = again(even, noise(1_300, 8) + even.dropFirst(700).dropLast(1_000) + noise(900, 9))
check(r.0 == even && r.1 < 300_000, "a white picture, moved (\(r.1) kept)")
var strips = Data()
for i in 0..<300 { strips += picture[i * 16_000 ..< (i + 1) * 16_000] + Data(repeating: 0, count: i % 7) }
r = again(Data(picture.prefix(4_800_000)), strips)
check(r.0 == picture.prefix(4_800_000) && r.1 < 10_000, "strips moved by different amounts (\(r.1) kept)")
r = again(Data("tiny".utf8), Data("other".utf8))
check(r.0 == Data("tiny".utf8), "a tiny file is kept whole")

check(OriginalPicture(original: picture, turned: Data()) == nil, "an empty result is refused")
check(OriginalPicture(original: picture, turned: noise(5_000_000, 10)) == nil, "rubbish is refused")
check(OriginalPicture(original: picture, turned: picture.prefix(3_500_000)) == nil, "a cut-off result is refused")
check(OriginalPicture(original: picture + noise(3_000_000, 11), turned: one) == nil, "a lost video at the end is refused")
var holed = picture; holed.replaceSubrange(2_000_000..<3_200_000, with: Data(count: 1_200_000))
check(OriginalPicture(original: picture, turned: holed) == nil, "a hole in the middle is refused")
let large = noise(20_000_000, 12), start = Date()
check(OriginalPicture(original: large, turned: noise(20_000_000, 13)) == nil, "20 MB of rubbish is refused")
check(Date().timeIntervalSince(start) < 20, "and that ends soon (\(Int(Date().timeIntervalSince(start) * 1000)) ms)")

// The file work, with an honest and a lying service.
func error(_ work: () throws -> Void) -> String {
    do { try work(); return "none" } catch let e as PictureTurn.Failure { return "\(e)" } catch { return "other" }
}
let file = put("photo.jpg", picture)
chmod(file.path, 0o640)
_ = "red".withCString { setxattr(file.path, "user.test", $0, 3, 0, 0) }
func turn(_ data: Data?, says: Bool = true, right: Bool = true, same: Bool = true) -> String {
    error { _ = try PictureTurn.turn(file, isSame: { same }, write: { copy in if let data { try? data.write(to: copy) }; return says }, looksRight: { _ in right }) }
}
check(turn(one, says: false) == "unsupported" && read(file) == picture, "the service says no: the picture stays")
check(turn(Data()) == "damaged" && read(file) == picture, "empty file, service says yes: the picture stays")
check(turn(nil) == "other" && read(file) == picture, "no file, service says yes: the picture stays")
check(turn(noise(5_000_000, 20)) == "wouldLose" && read(file) == picture, "rubbish, service says yes: the picture stays")
check(turn(Data(picture.prefix(3_000_000))) == "wouldLose" && read(file) == picture, "cut off, service says yes: the picture stays")
check(turn(picture + noise(2_000_000, 21)) == "damaged" && read(file) == picture, "far too long: the picture stays")
check(turn(one, right: false) == "damaged" && read(file) == picture, "it does not look right: the picture stays")
check(turn(one, same: false) == "other" && read(file) == picture, "the file was renamed meanwhile: nothing is swapped")

let back = need("turn") { try PictureTurn.turn(file, isSame: { true }, write: { (try? one.write(to: $0)) != nil }, looksRight: { _ in true }) }
var mode = stat(); stat(file.path, &mode)
check(read(file) == one && mode.st_mode & 0o777 == 0o640 && getxattr(file.path, "user.test", nil, 0, 0, 0) == 3, "turned; permissions and tags kept")
check(need("restore", { try PictureTurn.restore(file, from: back, isSame: { true }) }) && read(file) == picture, "Undo: the original byte for byte")
stat(file.path, &mode)
check(mode.st_mode & 0o777 == 0o640 && getxattr(file.path, "user.test", nil, 0, 0, 0) == 3, "Undo: permissions and tags kept")
check(!need("restore", { try PictureTurn.restore(file, from: back, isSame: { true }) }) && read(file) == picture, "changed since the turn: Undo leaves it alone")

// A small file is accepted whatever it is, and still comes back.
let small = put("small.png", noise(4_000, 30))
let smallBack = need("small") { try PictureTurn.turn(small, isSame: { true }, write: { (try? noise(4_200, 31).write(to: $0)) != nil }, looksRight: { _ in true }) }
check(read(small) == noise(4_200, 31) && (try? PictureTurn.restore(small, from: smallBack, isSame: { true })) == true && read(small) == noise(4_000, 30),
      "a small file replaced by rubbish comes back with Undo")

try? FileManager.default.removeItem(at: dir)
if failures > 0 { print("\(failures) failed"); exit(1) }
print("picture turn tests passed")
