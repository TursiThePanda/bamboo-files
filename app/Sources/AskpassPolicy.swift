/// What the askpass helper may do for one question, decided by who asked it.
///
/// With ProxyJump, ssh starts a second ssh for the jump host that inherits Bamboo's askpass
/// environment. Only the ssh that Bamboo started itself (`direct`) asks on behalf of the server the
/// person opened; the jump host's ssh asks about another machine, so its question must not use,
/// count against or be remembered for that server.
struct AskpassPolicy: Equatable {
    /// May answer from the server's saved Keychain password.
    let usesSavedPassword: Bool
    /// Counts toward the attempts of this login (the second question means "wrong password").
    let countsAttempt: Bool
    /// Offers Remember and keeps a typed password waiting for the server.
    let offersRemember: Bool
    /// May say the question is about the server the person opened (user@host from Bamboo).
    let namesTarget: Bool

    /// A ProxyJump host's ssh asks again for the same thing when its password was refused. These
    /// questions are not counted (`countsAttempt`), so the questions already asked in this login are
    /// kept as a list, one per line, and a question seen before is a retry. `seen` is what was kept
    /// so far (nil: nothing); `updated` is what to keep now.
    static func jumpRetry(prompt: String, seen: String?) -> (retry: Bool, updated: String) {
        let line = prompt.split(whereSeparator: \.isNewline).joined(separator: " ")
        let asked = seen.map { $0.split(separator: "\n").map(String.init) } ?? []
        if asked.contains(line) { return (true, asked.joined(separator: "\n")) }
        return (false, (asked + [line]).joined(separator: "\n"))
    }

    /// Once the person has cancelled a question (the marker file exists, whatever it holds), every
    /// later question of the same connection ends at once, so ssh cannot ask again.
    static func refusesAfterCancel(marker: String?) -> Bool { marker != nil }

    init(direct: Bool) {
        usesSavedPassword = direct
        countsAttempt = direct
        offersRemember = direct
        namesTarget = direct
    }
}
