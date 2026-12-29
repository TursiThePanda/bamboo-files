import Foundation

// Run with scripts/test.sh. Numbers from a file nobody vouches for (#141).
nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}
check(SafeNumber.whole(72.4) == 72 && SafeNumber.whole(-3.6) == -4, "ordinary numbers are rounded")
for bad in [Double.nan, .infinity, -.infinity, 9.3e18, -1e300] { check(SafeNumber.whole(bad) == nil, "\(bad) is no number of anything") }
check(SafeNumber.fourCharCode(0x61766331) == 0x61766331, "a codec")
check(SafeNumber.fourCharCode(-1) == nil && SafeNumber.fourCharCode(1 << 32) == nil && SafeNumber.fourCharCode(nil) == nil, "no codec")
check(SafeNumber.delay(.nan) == 0.1 && SafeNumber.delay(0) == 0.02 && SafeNumber.delay(.infinity) == 60 && SafeNumber.delay(0.5) == 0.5, "delays")
check(SafeNumber.isPictureSize(0, 0) && SafeNumber.isPictureSize(6000, 4000), "picture sizes, also not known")
check(!SafeNumber.isPictureSize(.max, 1) && !SafeNumber.isPictureSize(1, -1), "impossible picture sizes")
exit(failures == 0 ? 0 : 1)
