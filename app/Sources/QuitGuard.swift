import AppKit

/// Quitting while files are being copied or edits wait for a server (#50, #61). Quitting used to cut
/// a copy off, and the unfinished file stayed under its final name, looking complete.
@MainActor
enum QuitGuard {
    /// How long a cancelled job may take to clean up (a server may not answer) before Bamboo quits anyway.
    private static let patience: TimeInterval = 20

    static func ask() -> NSApplication.TerminateReply {
        let jobs = FileQueue.shared.visibleJobs
        let unsent = RemoteEdits.shared.unsentNames
        if jobs.isEmpty && unsent.isEmpty { return whenFinished { !FileQueue.isWorking && !RenameWork.shared.isWorking } }
        let alert = NSAlert()
        if jobs.isEmpty {
            alert.messageText = String(localized: "Quit before your changes are on the server?")
            alert.informativeText = SourceItems.names(unsent) + "\n\n"
                + String(localized: "Your version is kept on this Mac, and Bamboo Files offers to upload it at the next start.")
        } else {
            alert.messageText = String(localized: "Bamboo Files is still working. Quit anyway?")
            var what: [String] = []
            if jobs.contains(where: { $0.kind != .delete }) {
                what.append(String(localized: "What is not finished stops, and its incomplete copy is removed. What was already copied or moved stays so."))
            }
            if jobs.contains(where: { $0.kind == .delete }) {
                what.append(String(localized: "Deleting stops. What is already deleted cannot be restored."))
            }
            alert.informativeText = jobs.prefix(4).map(\.title).joined(separator: "\n") + (jobs.count > 4 ? "\n…" : "") + "\n\n"
                + what.joined(separator: "\n")
        }
        alert.addButton(withTitle: String(localized: "Quit", comment: "Button: quit the app although work is going on"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        // Return must not cut a copy off.
        alert.assignKeys(returnButton: nil, cancel: 1)
        guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        FileQueue.shared.cancelAll()
        return whenFinished { !FileQueue.isWorking && !RenameWork.shared.isWorking }
    }

    /// Quits when `isDone` says so, at once or a little later. A batch rename or an undo at work shows in no
    /// list and is over in a moment, so nobody is asked about it (#104).
    private static func whenFinished(_ isDone: @escaping @Sendable () -> Bool) -> NSApplication.TerminateReply {
        guard !isDone() else { FileQueue.shared.finishEnded(onlyDone: true); return .terminateNow }
        // The run loop is in a mode of its own now, and the main queue may stand still (when the quit
        // itself came from it), so a timer looks at the worker's own flag.
        let end = Date().addingTimeInterval(patience)
        let timer = Timer(timeInterval: 0.1, repeats: true) { timer in
            guard isDone() || Date() > end else { return }
            timer.invalidate()
            MainActor.assumeIsolated { FileQueue.shared.finishEnded(onlyDone: true); NSApp.reply(toApplicationShouldTerminate: true) }
        }
        RunLoop.main.add(timer, forMode: .common)
        RunLoop.main.add(timer, forMode: .modalPanel)
        return .terminateLater
    }
}
