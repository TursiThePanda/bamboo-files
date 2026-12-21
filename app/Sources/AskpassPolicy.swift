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

    init(direct: Bool) {
        usesSavedPassword = direct
        countsAttempt = direct
        offersRemember = direct
        namesTarget = direct
    }
}
