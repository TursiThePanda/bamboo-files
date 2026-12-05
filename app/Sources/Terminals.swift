import AppKit

/// Open in Terminal: a local folder opens in a new terminal window there; a folder on an SFTP
/// server opens an ssh session to that server that starts in the folder (what WinSCP's
/// "Open in PuTTY" does).
///
/// Every terminal app here is driven the same way, through Launch Services: the folder, or a
/// small .command script, is opened with the chosen app. Terminal, iTerm and Ghostty all declare
/// both document types, so no app needs its own AppleScript (which would also ask for the
/// Automation permission).
@MainActor
enum Terminals {
    static let appleTerminal = "com.apple.Terminal"

    /// Terminal apps worth offering, in the order the Settings menu lists them.
    private static let known = [
        appleTerminal, "com.mitchellh.ghostty", "com.googlecode.iterm2", "dev.warp.Warp-Stable",
        "com.github.wez.wezterm", "net.kovidgoyal.kitty", "org.alacritty", "co.zeit.hyper",
        "com.raphaelamorim.rio",
    ]

    struct App: Identifiable, Hashable {
        let id: String
        let url: URL
        let name: String
        let opensScripts: Bool
        var icon: NSImage {
            let image = NSWorkspace.shared.icon(forFile: url.path)
            image.size = NSSize(width: 16, height: 16)
            return image
        }
    }

    /// The installed terminals that can open a folder.
    static var installed: [App] {
        known.compactMap { id in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id),
                  let info = Bundle(url: url)?.infoDictionary else { return nil }
            let types = (info["CFBundleDocumentTypes"] as? [[String: Any]]) ?? []
            let utis = Set(types.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] })
            let extensions = Set(types.flatMap { $0["CFBundleTypeExtensions"] as? [String] ?? [] })
            // Terminal declares no folder type but opens folders all the same.
            let folders = id == appleTerminal || !utis.isDisjoint(with: ["public.directory", "public.folder"])
            guard folders else { return nil }
            let scripts = id == appleTerminal || extensions.contains("command")
                || !utis.isDisjoint(with: ["com.apple.terminal.shell-script", "public.unix-executable"])
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            return App(id: id, url: url, name: name, opensScripts: scripts)
        }
    }

    /// The app chosen in Settings, or Terminal when that app is gone.
    static var chosen: App? {
        let all = installed
        return all.first { $0.id == Settings.shared.terminalApp } ?? all.first { $0.id == appleTerminal }
    }

    /// True where Open in Terminal means something: a local folder, or a folder over SFTP.
    static func canOpen(_ url: URL) -> Bool { url.isFileURL || url.isSFTP }

    static func open(_ url: URL) {
        guard var app = chosen else { NSSound.beep(); return }
        let config = NSWorkspace.OpenConfiguration()
        if url.isFileURL {
            NSWorkspace.shared.open([url], withApplicationAt: app.url, configuration: config)
            return
        }
        guard url.isSFTP, let target = RemoteTarget(url) else { NSSound.beep(); return }
        if !app.opensScripts, let terminal = installed.first(where: { $0.id == appleTerminal }) { app = terminal }
        do {
            let script = try sshScript(target: target, path: url.path)
            NSWorkspace.shared.open([script], withApplicationAt: app.url, configuration: config)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    /// A throwaway .command script: ssh to the server, cd into the folder, then the login shell.
    /// It uses the Mac's ssh, so keys, the agent and ~/.ssh/config work as when typed by hand;
    /// a password is asked in the terminal itself.
    static func sshScript(target: RemoteTarget, path: String) throws -> URL {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("cz.red-panda.bamboo/terminal")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Old scripts: the terminal has read them long ago.
        for old in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            if let date = (try? old.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
               Date().timeIntervalSince(date) > 60 { try? FileManager.default.removeItem(at: old) }
        }

        // "/~/x" is the home folder in Bamboo's addresses; the server's shell knows it as ~.
        let cd: String
        if path == "/~" || path == "/~/" {
            cd = "cd"
        } else if path.hasPrefix("/~/") {
            cd = "cd ~/" + quote(String(path.dropFirst(3)))
        } else {
            cd = "cd " + quote(path.isEmpty ? "/" : path)
        }
        // If the folder is gone the session still opens, in the home folder.
        let remote = "\(cd) 2>/dev/null; exec \"$SHELL\" -l"

        var ssh = ["/usr/bin/ssh", "-t"]
        if let port = target.port { ssh += ["-p", String(port)] }
        if let user = target.user, !user.isEmpty { ssh += ["-l", quote(user)] }
        ssh += ["--", quote(target.host), quote(remote)]
        let text = """
        #!/bin/sh
        # Opened by Bamboo Files: ssh to \(oneLine(target.display)) in \(oneLine(path))
        clear
        exec \(ssh.joined(separator: " "))

        """
        let script = folder.appendingPathComponent("ssh-\(UUID().uuidString.prefix(8)).command")
        try text.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        return script
    }

    /// For the comment line: a newline in a folder name must not start a command of its own.
    private static func oneLine(_ s: String) -> String {
        s.components(separatedBy: .newlines).joined(separator: " ")
    }

    /// One argument for sh: in single quotes, with a ' inside written as '\''.
    private static func quote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
