import Foundation
import Security

// Run with scripts/test.sh. Never asks the Keychain anything: only what is made of its answers (#126).

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

let saved = try JSONEncoder().encode(["one", "two"])
check(KeychainReading(status: errSecSuccess, data: saved).passwords(adding: "new") == ["new", "one", "two"], "a new password goes in front")
check(KeychainReading(status: errSecSuccess, data: saved).passwords(adding: "two") == ["two", "one"], "a known one moves to the front")
check(KeychainReading(status: errSecSuccess, data: saved).passwords(adding: "new", limit: 2) == ["new", "one"], "the list has a limit")
check(KeychainReading(status: errSecItemNotFound, data: nil).passwords(adding: "new") == ["new"], "nothing saved yet: the first one")
for status in [errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed, errSecNotAvailable] {
    let reading = KeychainReading(status: status, data: nil)
    check(reading.passwords(adding: "new") == nil, "a refused read (\(status)) writes nothing")
    check(reading.passwords.isEmpty && reading.data == nil, "and gives nothing to try (\(status))")
}
check(KeychainReading(status: errSecSuccess, data: nil).passwords(adding: "new") == nil, "success without data is not an empty list")
check(KeychainReading(status: errSecSuccess, data: Data("rubbish".utf8)).passwords(adding: "new") == ["new"], "data that is no list is replaced")

exit(failures == 0 ? 0 : 1)
