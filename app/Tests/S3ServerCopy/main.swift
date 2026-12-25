import Foundation

// Run with scripts/test.sh. Compiled together with app/Sources/S3ServerCopy.swift only.

nonisolated(unsafe) var failures = 0   // the tests run on one thread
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
    var startHeaders: [String: String]?
    var wholeClass: String?
    var parts: [(Int, ClosedRange<Int64>)] = []
    var completed: [String]?
    var aborted = false
    init(size: Int64) { self.size = size }

    func copyWhole(storageClass: String?) throws {
        wholeClass = storageClass
        guard size <= 5 * GiB else { throw Boom() }
        wholeCopies += 1
    }
    func startUpload(headers: [String: String]) throws -> String { started += 1; startHeaders = headers; return "up1" }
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
    try S3ServerCopy.copy(size: s.size, sourceStorageClass: nil, userStorageClass: "", head: { [:] }, using: s)
    check(s.wholeCopies == 1 && s.started == 0, "an object of exactly 5 GiB is copied in one request")
}

// Big object: the fake would refuse a single copy, so the parts must carry it.
do {
    let s = FakeServer(size: 12 * GiB + 5)
    try S3ServerCopy.copy(size: s.size, sourceStorageClass: nil, userStorageClass: "", head: { [:] }, using: s)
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
    do { try S3ServerCopy.copy(size: s.size, sourceStorageClass: nil, userStorageClass: "", head: { [:] }, using: s) } catch { thrown = true }
    check(thrown, "a failed part is reported")
    check(s.aborted && s.completed == nil, "and the upload is aborted, not completed")
}

// A copy in parts carries the source's metadata and storage class into CreateMultipartUpload.
do {
    let head = ["Content-Type": "video/mp4", "content-disposition": "attachment", "Cache-Control": "max-age=60",
                "Content-Encoding": "gzip", "Content-Language": "cs", "Expires": "Thu, 01 Jan 2099 00:00:00 GMT",
                "X-Amz-Meta-Owner": "david", "x-amz-storage-class": "GLACIER_IR",
                "Content-Length": "123", "ETag": "\"abc\"", "Last-Modified": "now"]
    let s = FakeServer(size: 6 * GiB)
    try S3ServerCopy.copy(size: s.size, sourceStorageClass: "GLACIER_IR", userStorageClass: "", head: { head }, using: s)
    let h = s.startHeaders ?? [:]
    check(h["content-type"] == "video/mp4" && h["content-disposition"] == "attachment" && h["cache-control"] == "max-age=60",
          "Content-Type, Content-Disposition and Cache-Control reach CreateMultipartUpload")
    check(h["content-encoding"] == "gzip" && h["content-language"] == "cs" && h["expires"] == head["Expires"],
          "Content-Encoding, Content-Language and Expires too")
    check(h["x-amz-meta-owner"] == "david", "user metadata too")
    check(h["x-amz-storage-class"] == "GLACIER_IR", "the source's storage class too")
    check(h["content-length"] == nil && h["etag"] == nil && h["last-modified"] == nil, "but not headers that describe the response")

    let u = FakeServer(size: 6 * GiB)
    try S3ServerCopy.copy(size: u.size, sourceStorageClass: "GLACIER_IR", userStorageClass: "STANDARD_IA", head: { head }, using: u)
    check(u.startHeaders?["x-amz-storage-class"] == "STANDARD_IA", "the user's storage class wins over the source's")
}

// A small copy keeps the source's storage class too, unless the user chose one.
do {
    let a = FakeServer(size: GiB)
    try S3ServerCopy.copy(size: a.size, sourceStorageClass: "GLACIER_IR", userStorageClass: "", head: { [:] }, using: a)
    check(a.wholeClass == "GLACIER_IR", "a single-request copy asks for the source's storage class")
    let b = FakeServer(size: GiB)
    try S3ServerCopy.copy(size: b.size, sourceStorageClass: "GLACIER_IR", userStorageClass: "ONEZONE_IA", head: { [:] }, using: b)
    check(b.wholeClass == "ONEZONE_IA", "or the user's")
    let c = FakeServer(size: GiB)
    try S3ServerCopy.copy(size: c.size, sourceStorageClass: nil, userStorageClass: "", head: { [:] }, using: c)
    check(c.wholeClass == nil, "STANDARD is left to the default")
}

for name in ["abc", "my-bucket", "a.b.c", "1bucket9", String(repeating: "a", count: 63)] {
    check(S3BucketName.isValid(name), "bucket name: \(name.prefix(12)) is taken")
}
for name in ["", "ab", "New Folder", "my_bucket", "-abc", "abc-", "a..b", "čau", "Abc", "a/bc", String(repeating: "a", count: 64)] {
    check(!S3BucketName.isValid(name), "bucket name: \(name.prefix(12)) is refused")
}

exit(failures == 0 ? 0 : 1)
