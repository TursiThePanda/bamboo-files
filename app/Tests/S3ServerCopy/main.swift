import Foundation

// Run with scripts/test.sh. Compiled together with app/Sources/S3ServerCopy.swift only.

var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

struct Boom: Error {}
let GiB: Int64 = 1_073_741_824

/// A fake S3: a single copy above 5 GiB is refused, as the real one does.
final class FakeServer: S3CopyTransport {
    let size: Int64
    var failOnPart: Int?
    var wholeCopies = 0
    var started = 0
    var parts: [(Int, ClosedRange<Int64>)] = []
    var completed: [String]?
    var aborted = false
    init(size: Int64) { self.size = size }

    func copyWhole() throws {
        guard size <= 5 * GiB else { throw Boom() }
        wholeCopies += 1
    }
    func startUpload() throws -> String { started += 1; return "up1" }
    func copyPart(uploadID: String, number: Int, range: ClosedRange<Int64>) throws -> String {
        if number == failOnPart { throw Boom() }
        parts.append((number, range))
        return "etag\(number)"
    }
    func complete(uploadID: String, etags: [String]) throws { completed = etags }
    func abort(uploadID: String) { aborted = true }
}

// Splitting: the parts follow each other, cover every byte once, and only the last may be short.
do {
    let r = S3ServerCopy.ranges(size: 5 * GiB + 1)
    check(r.count == 6, "5 GiB + 1 byte is 5 whole parts and a 1 byte part")
    check(r.first == 0...(GiB - 1), "first part is the first GiB")
    check(r.last == (5 * GiB)...(5 * GiB), "last part is the single remaining byte")
    check(zip(r, r.dropFirst()).allSatisfy { $0.upperBound + 1 == $1.lowerBound }, "parts are contiguous")
    check(S3ServerCopy.ranges(size: 3 * GiB).count == 3, "an exact multiple has no empty last part")
    check(S3ServerCopy.ranges(size: 0).isEmpty, "an empty object has no parts")
}

// A huge object does not need more than 10 000 parts.
do {
    let size = 20_000 * GiB
    let r = S3ServerCopy.ranges(size: size)
    check(r.count <= 10_000, "20 000 GiB stays within 10 000 parts")
    check(r.last?.upperBound == size - 1, "and still covers the whole object")
    check(r.dropLast().allSatisfy { $0.count <= Int(5 * GiB) }, "and no part is over 5 GiB")
}

// Small object: one plain copy.
do {
    let s = FakeServer(size: 5 * GiB)
    try S3ServerCopy.copy(size: s.size, using: s)
    check(s.wholeCopies == 1 && s.started == 0, "an object of exactly 5 GiB is copied in one request")
}

// Big object: the fake would refuse a single copy, so the parts must carry it.
do {
    let s = FakeServer(size: 12 * GiB + 5)
    try S3ServerCopy.copy(size: s.size, using: s)
    check(s.wholeCopies == 0, "a big object is not sent as a single copy")
    check(s.parts.map { $0.0 } == Array(1...13), "parts are numbered from 1 in order")
    check(s.completed == (1...13).map { "etag\($0)" }, "the upload is completed with every part's ETag")
    check(!s.aborted, "a good copy is not aborted")
}

// A failing part aborts the upload and reports the error.
do {
    let s = FakeServer(size: 12 * GiB)
    s.failOnPart = 3
    var thrown = false
    do { try S3ServerCopy.copy(size: s.size, using: s) } catch { thrown = true }
    check(thrown, "a failed part is reported")
    check(s.aborted && s.completed == nil, "and the upload is aborted, not completed")
}

exit(failures == 0 ? 0 : 1)
