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

// A jump host that asks the same question again was refused: the second time is a retry.
let first = AskpassPolicy.jumpRetry(prompt: "me@jump's password:", seen: nil)
check(!first.retry, "jump: the first question is not a retry")
let again = AskpassPolicy.jumpRetry(prompt: "me@jump's password:", seen: first.updated)
check(again.retry, "jump: the same question again is a retry")
check(AskpassPolicy.jumpRetry(prompt: "me@jump's password:", seen: again.updated).retry, "jump: and the third time too")
let other = AskpassPolicy.jumpRetry(prompt: "me@other's password:", seen: first.updated)
check(!other.retry, "jump: another jump host's question is not a retry")
check(AskpassPolicy.jumpRetry(prompt: "me@jump's password:", seen: other.updated).retry, "jump: the first host asking again is a retry after the other asked")
check(!AskpassPolicy.jumpRetry(prompt: "a\nb", seen: "a").retry, "jump: a question with a line break is one line, not two")
check(AskpassPolicy.jumpRetry(prompt: "a\nb", seen: AskpassPolicy.jumpRetry(prompt: "a\nb", seen: nil).updated).retry, "jump: and is found again")

// Cancel ends the connection: the next question is refused at once.
check(!AskpassPolicy.refusesAfterCancel(marker: nil), "cancel: no marker, the question is asked")
check(AskpassPolicy.refusesAfterCancel(marker: "1"), "cancel: marker, the question is refused")
check(AskpassPolicy.refusesAfterCancel(marker: ""), "cancel: an empty marker still refuses")

print(failures == 0 ? "ALL OK" : "\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
