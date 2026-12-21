import Foundation

nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok   \(what)" : "FAIL \(what)"); if !ok { failures += 1 } }

var v = ThumbVerdict()
// The service being down is never counted, however often it happens.
for _ in 0..<10 { check(v.decide("a", .unavailable, fileExists: true) == .nothing, "unavailable: nothing") }
check(!v.giveUp("a"), "unavailable: never gives up")
// No answer: three tries, the file stays.
for _ in 0..<3 { check(v.decide("b", .noAnswer, fileExists: true) == .nothing, "noAnswer: file kept") }
check(v.giveUp("b"), "noAnswer: gives up after 3")
// Not a picture: delete, one more try, then give up.
check(v.decide("c", .notAPicture, fileExists: true) == .deleteFile, "notAPicture: file deleted")
check(!v.giveUp("c"), "notAPicture: one more try")
check(v.decide("c", .notAPicture, fileExists: true) == .deleteFile, "notAPicture: deleted again")
check(v.giveUp("c"), "notAPicture: gives up after 2")
// A file that is gone is not the picture's fault.
check(v.decide("d", .notAPicture, fileExists: false) == .nothing && !v.giveUp("d"), "gone file: not counted")
check(v.decide("e", .image, fileExists: true) == .use, "image: used")
print(failures == 0 ? "ALL OK" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
