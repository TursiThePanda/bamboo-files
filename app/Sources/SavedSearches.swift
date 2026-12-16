import Combine
import Foundation

/// A search by name in one folder, kept under a name of the person's choosing. Only the query is
/// saved; the results are counted again each time it is opened.
struct SavedSearch: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var text: String
    var folder: String
    var folderURL: URL { URL(fileURLWithPath: folder) }
    /// Name offered when saving: the text and the folder it was searched in.
    static func defaultName(text: String, folder: String) -> String {
        "\(text) – \((folder as NSString).lastPathComponent)"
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

    /// Saves the search; nil when the text is empty. The same text in the same folder is kept
    /// once: saving it again returns the existing entry.
    @discardableResult
    func add(name: String?, text: String, folder: String) -> SavedSearch? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let existing = items.first(where: { $0.text == text && $0.folder == folder }) { return existing }
        let given = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let search = SavedSearch(name: given.isEmpty ? SavedSearch.defaultName(text: text, folder: folder) : given,
                                 text: text, folder: folder)
        items.append(search)
        return search
    }

    func remove(_ id: SavedSearch.ID) { items.removeAll { $0.id == id } }

    func rename(_ id: SavedSearch.ID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let i = items.firstIndex(where: { $0.id == id }), !name.isEmpty else { return }
        items[i].name = name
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
