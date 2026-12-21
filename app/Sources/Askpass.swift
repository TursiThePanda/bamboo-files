import AppKit

/// ssh asks for passwords and host key confirmations through SSH_ASKPASS. Bamboo points that at
/// its own executable: started with BAMBOO_ASKPASS=1, it shows one dialog (or answers from the
/// Keychain), prints the answer for ssh and exits. ssh passes the question as the first argument.
enum Askpass {
    /// The environment for an ssh process started by Bamboo.
    static func environment(for target: RemoteTarget, serverID: UUID?) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["SSH_ASKPASS"] = Bundle.main.executablePath ?? CommandLine.arguments[0]
        env["SSH_ASKPASS_REQUIRE"] = "force"
        env["DISPLAY"] = env["DISPLAY"] ?? ":0"
        env["BAMBOO_ASKPASS"] = "1"
        env["BAMBOO_ASKPASS_TARGET"] = target.display
        if let serverID { env["BAMBOO_SERVER_ID"] = serverID.uuidString }
        // Counts the password questions of this one connection: the first may come from the
        // Keychain, a second means it was wrong and the person is asked.
        let state = FileManager.default.temporaryDirectory.appendingPathComponent("bamboo-askpass-\(UUID().uuidString)")
        env["BAMBOO_ASKPASS_STATE"] = state.path
        if let serverID {
            // Whether the server has a password of its own in the Keychain, for the start state of
            // Remember. Read here, in the app: during "Connect to Server" the entry may be the typed
            // password lent for this one connection, which is not a saved one.
            env["BAMBOO_ASKPASS_SAVED"] = hasSavedPassword(serverID) ? "1" : "0"
            // A password left waiting by a login that never ended (quit, crash) goes now.
            Keychain.delete(pendingID(for: serverID))
        }
        return env
    }

    private static let oneTimeLock = NSLock()
    nonisolated(unsafe) private static var oneTime: [UUID: Bool] = [:]

    /// "Connect to Server" lends the typed password to the server's Keychain entry for one connection:
    /// `hadSaved` says whether the server had a password of its own before.
    static func lendPassword(to id: UUID, hadSaved: Bool) { oneTimeLock.withLock { oneTime[id] = hadSaved } }
    static func endLoan(of id: UUID) { oneTimeLock.withLock { oneTime[id] = nil } }

    /// True when the server has a password of its own in the Keychain (not one lent for this connection).
    static func hasSavedPassword(_ id: UUID) -> Bool {
        if let lent = oneTimeLock.withLock({ oneTime[id] }) { return lent }
        return Keychain.get(id) != nil
    }

    /// Where a password typed with Remember waits until ssh has accepted it: a Keychain entry derived
    /// from the server's id, so the next login overwrites it and removing the server deletes it.
    /// (Connect to Server ignores a second login to a server while one is connecting, so two
    /// logins to one server do not normally share it.)
    static func pendingID(for server: UUID) -> UUID {
        var b = server.uuid
        b.0 ^= 0xA5; b.15 ^= 0x5A
        return UUID(uuid: b)
    }

    /// The file beside the counter that carries the Remember choice of the last question (never the password).
    static func rememberPath(_ statePath: String) -> String { statePath + ".remember" }

    /// The file beside the counter that lists the questions a ProxyJump host's ssh has asked (never an answer).
    static func jumpPath(_ statePath: String) -> String { statePath + ".jump" }

    /// The file beside the counter that says the person pressed Cancel in a question of this connection.
    static func cancelledPath(_ statePath: String) -> String { statePath + ".cancelled" }

    /// Cancel ends the connection, not just the question: ssh takes the helper's exit(1) for an empty
    /// answer and asks again, so the helper notes the Cancel and refuses every later question.
    private static func cancel(_ statePath: String?) -> Never {
        if let statePath { try? "1".write(toFile: cancelledPath(statePath), atomically: true, encoding: .utf8) }
        exit(1)
    }

    /// Called when ssh has logged in or ended: a typed password the person wanted kept is moved to
    /// the server's Keychain entry. A refused one never gets there. Always clears the waiting copy.
    /// (Both ends can run at once on different threads; at worst the password is lost, never a wrong one saved.)
    static func settle(serverID: UUID?, accepted: Bool) {
        guard let serverID else { return }
        let pending = pendingID(for: serverID)
        if accepted, let password = Keychain.get(pending) { _ = Keychain.set(password, for: serverID) }
        Keychain.delete(pending)
    }

    /// True when the parent is /usr/bin/ssh and that ssh was started by this same program
    /// (the running Bamboo Files).
    private static func askedByBamboosSSH() -> Bool {
        let ssh = getppid()
        guard executablePath(of: ssh) == "/usr/bin/ssh", let parent = parentID(of: ssh),
              let own = Bundle.main.executableURL?.resolvingSymlinksInPath().path else { return false }
        return executablePath(of: parent).map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path } == own
    }

    private static func executablePath(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private static func parentID(of pid: pid_t) -> pid_t? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return pid_t(info.pbi_ppid)
    }

    static var isAskpassRun: Bool { ProcessInfo.processInfo.environment["BAMBOO_ASKPASS"] == "1" }

    /// Runs in the helper process; never returns.
    @MainActor
    static func run() -> Never {
        let env = ProcessInfo.processInfo.environment
        let prompt = CommandLine.arguments.dropFirst().joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let target = env["BAMBOO_ASKPASS_TARGET"] ?? String(localized: "the server", comment: "Stands in for user@host in the password dialogs")
        let serverID = env["BAMBOO_SERVER_ID"].flatMap(UUID.init(uuidString:))
        let statePath = env["BAMBOO_ASKPASS_STATE"]

        // Already cancelled in this connection: no window, no Keychain, ssh gets nothing.
        if AskpassPolicy.refusesAfterCancel(marker: statePath.flatMap { try? String(contentsOfFile: cancelledPath($0), encoding: .utf8) }) { exit(1) }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.activate(ignoringOtherApps: true)

        // Who asks decides what may be used, counted or remembered (see AskpassPolicy).
        let policy = AskpassPolicy(direct: askedByBamboosSSH())
        let lower = prompt.lowercased()
        // Prompts written by the server (keyboard-interactive) start with "(user@host)" in OpenSSH;
        // ssh's own questions do not. A server could otherwise word its question like ssh's
        // "Enter passphrase for key" and be handed the passphrase of a local key.
        let fromServer = prompt.hasPrefix("(")
        let localKey = !fromServer && prompt.hasPrefix("Enter passphrase for key ")
        if !fromServer && prompt.hasPrefix("The authenticity of host") && lower.contains("yes/no") {
            // "The authenticity of host ... can't be established. ED25519 key fingerprint is SHA256:..."
            let alert = NSAlert()
            alert.messageText = policy.namesTarget ? String(localized: "First connection to \(target)", comment: "%@ is user@host")
                : String(localized: "First connection to a server on the way", comment: "Title when a ProxyJump host, not the opened server, asks about its key")
            alert.informativeText = String(localized: """
                Bamboo has not connected to this server before, so its identity cannot be checked yet. \
                If you know the server, compare the fingerprint below with the one it shows; \
                after this the Mac remembers the key and warns if it ever changes.

                \(prompt)
                """, comment: "%@ is ssh's own question with the key fingerprint")
            alert.addButton(withTitle: String(localized: "Connect"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            // No default button: Return must not accept a key nobody compared.
            alert.assignKeys(returnButton: nil, cancel: 1)
            answer(alert.runModal() == .alertFirstButtonReturn ? "yes" : "no")
        }

        if lower.contains("password") && !localKey {
            let attempt = statePath.flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }.flatMap { Int($0) } ?? 0
            // Only the ssh that Bamboo started counts: a ProxyJump host's failed tries are not the
            // target's.
            if policy.countsAttempt, let statePath { try? String(attempt + 1).write(toFile: statePath, atomically: true, encoding: .utf8) }
            // A saved password goes only to the ssh that Bamboo itself started for this server.
            // Anyone can start this program with BAMBOO_ASKPASS set; without the check it would
            // print any saved password. A ProxyJump host's ssh is a child of that ssh, not of
            // Bamboo, so it does not get the target's password either.
            if attempt == 0, let serverID, policy.usesSavedPassword, let saved = Keychain.get(serverID) { answer(saved) }
            // The jump host's question is shown with ssh's own words (they hold its user@host),
            // as foreign input in the detail, and says nothing about the opened server.
            var jumpRetry = false
            if !policy.namesTarget, let statePath {
                let kept = Self.jumpPath(statePath)
                let seen = AskpassPolicy.jumpRetry(prompt: prompt, seen: try? String(contentsOfFile: kept, encoding: .utf8))
                jumpRetry = seen.retry
                try? seen.updated.write(toFile: kept, atomically: true, encoding: .utf8)
            }
            let title = !policy.namesTarget
                ? (jumpRetry ? String(localized: "Wrong password for a server on the way. Try again.", comment: "Title when a ProxyJump host refused the password and asks again; ssh's own question follows")
                    : String(localized: "Password for a server on the way", comment: "Title when a ProxyJump host, not the opened server, asks; ssh's own question follows"))
                : attempt == 0 ? String(localized: "Password for \(target)", comment: "%@ is user@host")
                : String(localized: "Wrong password for \(target). Try again.", comment: "%@ is user@host")
            // Remember starts as the person left it at the last question of this login; at the
            // first it is on only when the server has a password in the Keychain already.
            let rememberPath = statePath.map(Self.rememberPath)
            let previous = rememberPath.flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }.map { $0 == "1" }
            let startOn = previous ?? (env["BAMBOO_ASKPASS_SAVED"] == "1")
            let offer = policy.offersRemember && serverID != nil
            // The answer goes to the machine on the way, which is not the server that was opened.
            let detail = policy.namesTarget ? prompt
                : prompt + "\n\n" + String(localized: "Your answer is sent to the server on the way, not to the server you opened.")
            guard let (password, remember) = askSecret(title: title, detail: detail, offerKeychain: offer, remember: startOn) else { cancel(statePath) }
            if policy.offersRemember, let rememberPath { try? (remember ? "1" : "0").write(toFile: rememberPath, atomically: true, encoding: .utf8) }
            // Not into the server's entry yet: ssh may refuse it (see settle).
            if policy.offersRemember, let serverID {
                let pending = pendingID(for: serverID)
                if remember { _ = Keychain.set(password, for: pending) } else { Keychain.delete(pending) }
            }
            answer(password)
        }

        // A key passphrase, a one-time code, anything else the server asks.
        let title = localKey ? String(localized: "Passphrase for your SSH key")
            : !policy.namesTarget ? String(localized: "A server on the way asks:", comment: "Title when a ProxyJump host, not the opened server, asks; its question follows")
            : String(localized: "\(target) asks:", comment: "%@ is user@host; a question from the server follows")
        let detail = localKey ? prompt
            : String(localized: "\(prompt)\n\nThis question comes from the server; your answer is sent to it.", comment: "%@ is the server's question")
        guard let (secret, _) = askSecret(title: title, detail: detail, offerKeychain: false, remember: false) else {
            // A key passphrase is not repeated: ssh drops that key and goes on to the next key or
            // the password, so no mark here, or Cancel would take the fallback logins away.
            if localKey { exit(1) }
            cancel(statePath)
        }
        answer(secret)
    }

    private static func answer(_ text: String) -> Never {
        FileHandle.standardOutput.write(Data((text + "\n").utf8))
        exit(0)
    }

    /// The question of an FTP login that has no password or was refused. `remember` is nil when there
    /// is no saved server to keep it for, else the starting state of the checkbox. Cancel gives nil.
    @MainActor
    static func askFTPPassword(target: RemoteTarget, wrong: Bool, remember: Bool?) -> (password: String, remember: Bool)? {
        let who = target.display
        let title = wrong ? String(localized: "Wrong password for \(who). Try again.", comment: "%@ is user@host")
            : String(localized: "Password for \(who)", comment: "%@ is user@host")
        guard let (password, remember) = askSecret(title: title, detail: "", offerKeychain: remember != nil, remember: remember ?? false) else { return nil }
        return (password, remember)
    }

    @MainActor
    private static func askSecret(title: String, detail: String, offerKeychain: Bool, remember: Bool) -> (String, Bool)? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: String(localized: "Connect"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        if offerKeychain {
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = String(localized: "Remember in the Keychain")
            alert.suppressionButton?.state = remember ? .on : .off
        }
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return (field.stringValue, alert.suppressionButton?.state == .on)
    }
}
