import AppKit

/// Edit > Undo and Redo for file operations on this Mac, as in Finder: Move to Trash, Rename,
/// Move, Copy, Duplicate, New Folder and New Text File.
///
/// Every one of them is described as items that went from one place to another, or as items
/// that were created. Undoing a move moves the items back; undoing a creation moves the new items
/// to the Trash (which Redo takes them out of again). Server operations are not undoable: a server
/// has no Trash to take a deleted file back from.
///
/// The undo steps go to the undo manager of the browser window in front, which is what Edit > Undo
/// uses there. A copy or move that ends later registers with the window it was started in, even
/// when another app or another window is in front by then.
@MainActor
enum FileUndo {
    struct Step { let from: URL; let to: URL }

    private final class Target {}
    private static let target = Target()

    /// The front browser window's undo manager. Settings, Get Info and Help keep their own.
    static var current: UndoManager? {
        let browser = NSApp.orderedWindows.first(where: NavigationGestures.isBrowser)
        return (browser ?? NSApp.keyWindow ?? NSApp.mainWindow)?.undoManager
    }

    /// Items moved (or renamed, or trashed) from `from` to `to`. Undo puts them back.
    static func moved(_ steps: [Step], action: String, in given: UndoManager? = nil) {
        let steps = steps.filter { $0.from.isFileURL && $0.to.isFileURL }
        guard !steps.isEmpty, let manager = given ?? current else { return }
        manager.registerUndo(withTarget: target) { _ in
            MainActor.assumeIsolated {
                let back = steps.compactMap { step -> Step? in
                    move(step.to, to: step.from) ? Step(from: step.to, to: step.from) : nil
                }
                if back.count < steps.count {
                    Alerts.error(String(localized: "Some items could not be put back"),
                                 detail: String(localized: "They were moved, renamed or deleted since, or something else has their name now."))
                }
                // Registered while undoing, this becomes the redo (and the other way round).
                moved(back, action: action, in: manager)
            }
        }
        manager.setActionName(action)
    }

    /// Items that an operation made. Undo moves them to the Trash.
    static func created(_ urls: [URL], action: String, in given: UndoManager? = nil) {
        let urls = urls.filter(\.isFileURL)
        guard !urls.isEmpty, let manager = given ?? current else { return }
        manager.registerUndo(withTarget: target) { _ in
            MainActor.assumeIsolated {
                var trashed: [Step] = []
                for url in urls {
                    var result: NSURL?
                    if (try? FileManager.default.trashItem(at: url, resultingItemURL: &result)) != nil, let result {
                        trashed.append(Step(from: url, to: result as URL))
                    }
                }
                // Redo takes them out of the Trash again.
                moved(trashed, action: action, in: manager)
            }
        }
        manager.setActionName(action)
    }

    /// A batch rename. Undo and Redo run through `moveAll`, so swapped names go back as well.
    static func renamed(_ steps: [Step], action: String, in given: UndoManager? = nil) {
        guard !steps.isEmpty, let manager = given ?? current else { return }
        manager.registerUndo(withTarget: target) { _ in
            MainActor.assumeIsolated {
                let back = moveAll(steps.map { Step(from: $0.to, to: $0.from) })
                if back.count < steps.count {
                    Alerts.error(String(localized: "Some items could not be put back"),
                                 detail: String(localized: "They were moved, renamed or deleted since, or something else has their name now."))
                }
                renamed(back, action: action, in: manager)
            }
        }
        manager.setActionName(action)
    }

    /// Moves every item to a temporary name in its folder first and then to its target, so items
    /// can take each other's names (a→b, b→a) and a name can change only in case. An item whose
    /// target is taken by something outside the batch goes back to its old name. Returns the
    /// steps that were done.
    static func moveAll(_ steps: [Step]) -> [Step] {
        let fm = FileManager.default
        var parked: [(step: Step, temp: URL)] = []
        for step in steps {
            let temp = step.from.deletingLastPathComponent().appendingPathComponent(".bamboo-rename-\(UUID().uuidString)")
            if (try? fm.moveItem(at: step.from, to: temp)) != nil { parked.append((step, temp)) }
        }
        var done: [Step] = []
        for (step, temp) in parked {
            if !fm.fileExists(atPath: step.to.path), (try? fm.moveItem(at: temp, to: step.to)) != nil {
                done.append(step)
            } else {
                try? fm.moveItem(at: temp, to: step.from)
            }
        }
        return done
    }

    private static func move(_ source: URL, to target: URL) -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: source.path), !fm.fileExists(atPath: target.path) else { return false }
        do {
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: source, to: target)
            return true
        } catch {
            return false
        }
    }
}
