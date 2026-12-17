import AppKit

/// The question when a saved list cannot be read and the person changes it anyway.
enum SavedListAlert {
    /// True when they choose to start a new list; false keeps the stored data untouched.
    @MainActor
    static func askStartOver(_ what: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Your saved \(what) could not be read", comment: "%@ is a kind of list, such as servers")
        alert.informativeText = String(localized: "Bamboo kept a copy of the unreadable data. Changes are not saved while it stays unreadable. Starting a new list replaces the stored one.")
        alert.addButton(withTitle: String(localized: "Don’t Save"))
        alert.addButton(withTitle: String(localized: "Start a New List"))
        return alert.runModal() == .alertSecondButtonReturn
    }
}

extension RenameRuleStore {
    /// The store the batch rename sheet's Rules menu uses.
    @MainActor static let shared = RenameRuleStore {
        MainActor.assumeIsolated { SavedListAlert.askStartOver(String(localized: "rename rules")) }
    }
}

extension SavedSearchStore {
    /// The store the sidebar and the search field share.
    @MainActor static let shared = SavedSearchStore {
        MainActor.assumeIsolated { SavedListAlert.askStartOver(String(localized: "saved searches")) }
    }
}
