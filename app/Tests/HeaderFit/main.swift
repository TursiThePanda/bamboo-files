import Foundation

// What of the header fits at every width (#232): nothing may be wider than the header, and nothing may
// come back once it has gone while the window gets narrower.

nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String) { if !ok { failures += 1; print("FAIL \(what)") } }

func path(_ width: CGFloat, _ fit: HeaderFit) -> CGFloat {
    let nav = (fit.forward ? 2 : 1) * HeaderFit.slot + 8 + (fit.forward ? 2 : 0)
    let end = fit.isMenu ? HeaderFit.slot + 8 : 2 * HeaderFit.slot + HeaderFit.viewSlot + CGFloat(fit.extras) * HeaderFit.slot + 8
    return width - 3 * HeaderFit.gap - nav - end
}
for extras in 0...5 {
    var before: HeaderFit?
    for width in stride(from: CGFloat(1600), through: 276, by: -1) {
        let fit = HeaderFit(width: width, extras: extras)
        check(path(width, fit) >= 150, "path of \(path(width, fit)) at \(width) with \(extras)")
        if !fit.isMenu { check(path(width, fit) >= HeaderFit.minPath, "buttons and a path under the minimum at \(width)") }
        if let before {
            check(fit.extras <= before.extras, "a button came back at \(width)")
            check(!before.isMenu || fit.isMenu, "≡ went away at \(width)")
            check(before.forward || !fit.forward, "Forward came back at \(width)")
        }
        before = fit
    }
    check(before?.isMenu == true && before?.forward == false, "the narrowest header is ≡ without Forward")
    check(HeaderFit(width: 1600, extras: extras) == HeaderFit(width: 0, extras: extras), "wide, and not measured yet: everything")
}
check(!HeaderFit(width: 440, extras: 0).isMenu, "a common narrow window has no ≡")
print(failures == 0 ? "HeaderFit: all passed" : "HeaderFit: \(failures) failed")
exit(failures == 0 ? 0 : 1)
