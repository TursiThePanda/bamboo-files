import AppKit

/// The question when a saved list cannot be read and the person changes it anyway.
enum SavedListAlert {
    enum Kind {
        case servers, serverGroups, tags, favourites, renameRules, savedSearches

        /// A whole sentence for each kind: a kind name pasted into one sentence would not decline in every language.
        var title: String {
            switch self {
            case .servers: return String(localized: "Your saved servers could not be read")
            case .serverGroups: return String(localized: "Your server groups could not be read")
            case .tags: return String(localized: "Your tags could not be read")
            case .favourites: return String(localized: "Your favourites could not be read")
            case .renameRules: return String(localized: "Your rename rules could not be read")
            case .savedSearches: return String(localized: "Your saved searches could not be read")
            }
        }
    }

    /// True when they choose to start a new list; false keeps the stored data untouched.
    @MainActor
    static func askStartOver(_ kind: Kind) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = kind.title
        alert.informativeText = String(localized: "Bamboo kept a copy of the unreadable data. Changes are not saved while it stays unreadable. Starting a new list replaces the stored one.")
        alert.addButton(withTitle: String(localized: "Don’t Save"))
        alert.addButton(withTitle: String(localized: "Start a New List"))
        return alert.runModal() == .alertSecondButtonReturn
    }
}

extension RenameRuleStore {
    /// The store the batch rename sheet's Rules menu uses.
    @MainActor static let shared = RenameRuleStore {
        MainActor.assumeIsolated { SavedListAlert.askStartOver(.renameRules) }
    }
}

extension SavedSearchStore {
    /// The store the sidebar and the search field share.
    @MainActor static let shared = SavedSearchStore {
        MainActor.assumeIsolated { SavedListAlert.askStartOver(.savedSearches) }
    }
}
