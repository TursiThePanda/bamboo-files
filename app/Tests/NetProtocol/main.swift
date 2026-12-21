import Foundation

// Run with scripts/test.sh. WebDAV over https by default, over http only when asked.

nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

check(NetProtocol.webdav.scheme == "https", "WebDAV: https by default")
check(NetProtocol.webdav.scheme(plainHTTP: false) == "https", "WebDAV: plainHTTP off is https")
check(NetProtocol.webdav.scheme(plainHTTP: true) == "http", "WebDAV: plainHTTP on is http")
for p in NetProtocol.allCases where p != .webdav {
    check(p.scheme(plainHTTP: true) == p.rawValue && p.scheme == p.rawValue, "\(p.rawValue): scheme ignores plainHTTP")
}
check(NetProtocol.isPlainWebDAV(scheme: "http"), "prefill: http is plain")
check(NetProtocol.isPlainWebDAV(scheme: "webdav"), "prefill: webdav is plain")
check(NetProtocol.isPlainWebDAV(scheme: "HTTP"), "prefill: scheme is case-insensitive")
check(!NetProtocol.isPlainWebDAV(scheme: "https"), "prefill: https is not plain")
check(!NetProtocol.isPlainWebDAV(scheme: "davs"), "prefill: davs is not plain")

// A server saved by an older build has no plainHTTP: it stays https.
check((try? JSONDecoder().decode(NetProtocol.self, from: Data("\"webdav\"".utf8))) == .webdav, "saved protocol decodes")

print(failures == 0 ? "ALL OK" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
