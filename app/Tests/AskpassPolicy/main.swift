import Foundation

nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok   \(what)" : "FAIL \(what)"); if !ok { failures += 1 } }

// A question from the ssh that Bamboo started: everything as before.
let direct = AskpassPolicy(direct: true)
check(direct.usesSavedPassword, "direct: answers from the Keychain")
check(direct.countsAttempt, "direct: counts the attempt")
check(direct.offersRemember, "direct: offers Remember")
check(direct.namesTarget, "direct: names the server")

// A question from the ssh of a ProxyJump host: it belongs to another machine.
let jump = AskpassPolicy(direct: false)
check(!jump.usesSavedPassword, "jump: no saved password of the target")
check(!jump.countsAttempt, "jump: a failed try is not the target's")
check(!jump.offersRemember, "jump: no Remember, nothing kept pending")
check(!jump.namesTarget, "jump: does not name the target")

print(failures == 0 ? "ALL OK" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
