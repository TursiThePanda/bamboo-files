import AppKit

/// Edit > Select All, Copy, Cut and Paste for the files of the browser window in front.
///
/// The list view is an NSTableView and answers these itself. The icon view is SwiftUI, and
/// its onCopyCommand / onCommand(selectAll:) never enabled the menu items, so ⌘A, ⌘C, ⌘X
/// and ⌘V did nothing there. A responder added after the window does not stay: SwiftUI
/// resets the window's nextResponder. The app delegate is the last stop of the responder
/// chain, so a text field, the table or anything else that handles the action gets it
/// first, and only what is left over lands here and acts on the window's active tab.
extension AppDelegate: NSMenuItemValidation {
    @MainActor private static var frontTab: TabModel? {
        guard let window = NSApp.keyWindow else { return nil }
        return NavigationGestures.windowModel(for: window)?.activeTab
    }

    @objc func selectAll(_ sender: Any?) {
        MainActor.assumeIsolated {
            // A text being typed (the path bar) is what ⌘A selects, never the files behind it.
            if let editor = TextEditing.editor { editor.selectAll(nil); return }
            if Self.frontTab?.isEditingPath == true { return }
            guard let tab = Self.frontTab else { return }
            tab.selection = Set(tab.items.map(\.url))
            QuickLook.shared.update(tab.selectedURLs)
        }
    }

    @objc func copy(_ sender: Any?) {
        MainActor.assumeIsolated {
            guard let tab = Self.frontTab, !tab.selectedURLs.isEmpty else { return }
            Clipboard.copy(tab.selectedURLs)
        }
    }

    @objc func cut(_ sender: Any?) {
        MainActor.assumeIsolated {
            guard let tab = Self.frontTab, !tab.isVirtual, !tab.selectedURLs.isEmpty else { return }
            Clipboard.cut(tab.selectedURLs)
        }
    }

    @objc func paste(_ sender: Any?) {
        MainActor.assumeIsolated {
            guard let tab = Self.frontTab, !tab.isVirtual else { return }
            Clipboard.paste(into: tab.url)
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        MainActor.assumeIsolated {
            guard let tab = Self.frontTab else { return false }
            switch item.action {
            case #selector(selectAll(_:)): return !tab.items.isEmpty
            case #selector(copy(_:)): return !tab.selectedURLs.isEmpty
            case #selector(cut(_:)): return !tab.isVirtual && !tab.selectedURLs.isEmpty
            case #selector(paste(_:)): return !tab.isVirtual && !Clipboard.fileURLs(on: .general).isEmpty
            default: return true
            }
        }
    }
}
