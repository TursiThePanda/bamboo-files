import Foundation

// Run with scripts/test.sh. Compiled together with app/Sources/Provenance.swift only.

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

let safari = DownloadOrigin.parse(quarantine: "0083;5f3a1b2c;Safari;8F2C1A3E-0000-4000-8000-000000000000")
check(safari.app == "Safari", "the app is the third part")
check(safari.date == Date(timeIntervalSince1970: 0x5f3a1b2c), "the time is hexadecimal seconds")

let bare = DownloadOrigin.parse(quarantine: "0081")
check(bare.app == nil && bare.date == nil, "a mark with only flags has neither app nor time")

let noApp = DownloadOrigin.parse(quarantine: "0083;5f3a1b2c;;UUID")
check(noApp.app == nil && noApp.date != nil, "an empty app name is no app")

let junk = DownloadOrigin.parse(quarantine: "0083;zzzz;Mail")
check(junk.app == "Mail" && junk.date == nil, "an unreadable time is dropped, the app stays")

// A file with the two attributes, written as Safari writes them.
let base = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.temporaryDirectory
let dir = base.appendingPathComponent("bamboo-origin-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
atexit { try? FileManager.default.removeItem(at: dir) }   // also runs at exit(1); a defer does not
let file = dir.appendingPathComponent("a.zip")
try Data("x".utf8).write(to: file)

check(DownloadOrigin.read(file) == nil, "a file without the attributes has no origin")

let list = try PropertyListSerialization.data(fromPropertyList: ["https://example.com/a.zip", "https://example.com/"], format: .binary, options: 0)
_ = list.withUnsafeBytes { setxattr(file.path, "com.apple.metadata:kMDItemWhereFroms", $0.baseAddress, list.count, 0, 0) }
let mark = Array("0083;5f3a1b2c;Safari;ID".utf8)
setxattr(file.path, "com.apple.quarantine", mark, mark.count, 0, 0)

let origin = DownloadOrigin.read(file)
check(origin?.sources == ["https://example.com/a.zip", "https://example.com/"], "the addresses are read")
check(origin?.app == "Safari" && origin?.date != nil, "the app and time are read")

removexattr(file.path, "com.apple.metadata:kMDItemWhereFroms", 0)
check(DownloadOrigin.read(file)?.sources.isEmpty == true && DownloadOrigin.read(file)?.app == "Safari", "the mark alone is enough")

// Marks written by someone hostile.
let bidi = "https://a.example/\u{202E}gpj.exe\n\u{1B}[31m\u{200B}x"
let huge = String(repeating: "a", count: 1_000_000)
let big = try PropertyListSerialization.data(fromPropertyList: [huge], format: .binary, options: 0)
_ = big.withUnsafeBytes { setxattr(file.path, "com.apple.metadata:kMDItemWhereFroms", $0.baseAddress, big.count, 0, 0) }
check(DownloadOrigin.read(file)?.sources.isEmpty == true, "an oversized attribute is not read")

check(DownloadOrigin.clean(bidi, limit: DownloadOrigin.maxAddress) == "https://a.example/gpj.exe[31mx", "control, bidi and zero-width characters are dropped")
check(DownloadOrigin.clean(huge, limit: DownloadOrigin.maxAddress).count == DownloadOrigin.maxAddress, "a long address is cut")
let many = try PropertyListSerialization.data(fromPropertyList: (0..<100).map { "https://example.com/\($0)" }, format: .binary, options: 0)
_ = many.withUnsafeBytes { setxattr(file.path, "com.apple.metadata:kMDItemWhereFroms", $0.baseAddress, many.count, 0, 0) }
check(DownloadOrigin.read(file)?.sources.count == DownloadOrigin.maxAddresses, "only a few addresses are kept")
let evil = DownloadOrigin.parse(quarantine: "0083;5f3a1b2c;Sa\u{202E}fa\nri\(String(repeating: "x", count: 500));ID")
check(evil.app?.count == DownloadOrigin.maxApp && evil.app?.hasPrefix("Safari") == true, "the app name is plain and short")

if failures > 0 { print("\(failures) failed"); exit(1) }
print("all passed")
