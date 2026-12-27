import Combine
import Foundation

/// A search by name in one folder, kept under a name of the person's choosing. Only the query is
/// saved; the results are counted again each time it is opened.
struct SavedSearch: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var text: String
    /// The folder's path: on this Mac, or on the server when `address` is set.
    var folder: String
    /// A search on a server (SFTP, FTP, S3): the address of the folder, with protocol, user, host,
    /// port and path, and never a password or a key. Searches saved before servers could be searched
    /// have none and are local.
    var address: String?
    /// Said to be a folder, else the address asks the disk, which may be a share that sleeps (#108).
    var folderURL: URL { URL(fileURLWithPath: folder, isDirectory: true) }
    var isServer: Bool { address != nil }
    var serverURL: URL? { address.flatMap { URL(string: $0) } }
    /// Name offered when saving: the text and the folder it was searched in (and the server, if it is one).
    static func defaultName(text: String, folder: String, host: String? = nil) -> String {
        let last = (folder as NSString).lastPathComponent
        guard let host else { return "\(text) – \(last)" }
        return last.isEmpty || last == "/" ? "\(text) – \(host)" : "\(text) – \(last) · \(host)"
    }
}

/// Sidebar "Searches" section: the saved searches, in the order the person arranged them.
/// Local to this Mac (UserDefaults), kept with the same SavedList as favourites.
final class SavedSearchStore: ObservableObject {
    static let key = "savedSearches"

    @Published var items: [SavedSearch] { didSet { writer.save(items) } }

    private let writer: SavedList.Writer<SavedSearch>

    init(defaults: UserDefaults = .standard, askStartOver: (() -> Bool)? = nil) {
        let saved = SavedList.load(SavedSearch.self, key: Self.key, defaults: defaults)
        writer = SavedList.Writer(key: Self.key, base: saved ?? [], defaults: defaults, askStartOver: askStartOver)
        items = saved ?? []
    }

    /// Saves the search; nil when the text is empty. The same text in the same folder (on the same
    /// server) is kept once: saving it again returns the existing entry. The same text and path on
    /// two servers are two searches.
    @discardableResult
    func add(name: String?, text: String, folder: String, address: String? = nil) -> SavedSearch? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let existing = items.first(where: { $0.text == text && $0.folder == folder && $0.address == address }) { return existing }
        let given = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let search = SavedSearch(name: given.isEmpty ? SavedSearch.defaultName(text: text, folder: folder) : given,
                                 text: text, folder: folder, address: address)
        items.append(search)
        return search
    }

    func remove(_ id: SavedSearch.ID) { items.removeAll { $0.id == id } }

    func rename(_ id: SavedSearch.ID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let i = items.firstIndex(where: { $0.id == id }), !name.isEmpty else { return }
        items[i].name = name
    }

    /// The saved search a search on a server shows: the same text in the same folder, by the
    /// address `ServerSearch.address(of:)` gives. nil when the text is not a saved one.
    static func match(in items: [SavedSearch], text: String, address: String?) -> SavedSearch.ID? {
        guard let address else { return nil }
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.first { $0.address == address && $0.text == text }?.id
    }

    func move(from source: IndexSet, to destination: Int) {
        var list = items
        let moving = source.sorted().map { list[$0] }
        let before = source.filter { $0 < destination }.count
        for i in source.sorted(by: >) { list.remove(at: i) }
        list.insert(contentsOf: moving, at: destination - before)
        items = list
    }
}

/// Whether a saved search on a server may still open once the connection is made. Connecting takes
/// a while: the window may close, the second pane may be turned off, the tab may leave its folder.
/// Kept apart from the views so each case can be tested without a window.
enum SavedSearchOpening {
    struct Situation {
        /// The window the click was in has closed (its model lives on).
        var windowClosed: Bool
        /// The pane clicked in is still in the window.
        var paneExists: Bool
        /// That pane is on screen: the first one, or either when two panes are shown.
        var paneVisible: Bool
        /// The tab clicked in is still in that pane.
        var tabExists: Bool
        /// The tab still shows the folder it showed at the click.
        var tabStayed: Bool
    }

    static func mayOpen(_ s: Situation, newTab: Bool) -> Bool {
        guard !s.windowClosed, s.paneExists, s.paneVisible else { return false }
        return newTab || (s.tabExists && s.tabStayed)
    }
}
