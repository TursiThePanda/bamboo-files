import AppKit
import Combine

struct Favorite: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var path: String
    /// A favourite is a folder: said here, so that the disk is not asked (see URL.plainPath).
    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
}

/// Sidebar favourites. Starts with the usual home folders; the user can change everything.
@MainActor
final class FavoritesStore: ObservableObject {
    static let shared = FavoritesStore()
    private let key = "favorites"

    @Published var items: [Favorite] { didSet { writer.save(items) } }

    private let writer: SavedList.Writer<Favorite>

    private init() {
        let saved = SavedList.load(Favorite.self, key: key)
        writer = SavedList.Writer(key: key, base: saved ?? []) { SavedListAlert.askStartOver(.favourites) }
        items = saved ?? FavoritesStore.defaults()
    }

    static func defaults() -> [Favorite] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        var list = [Favorite(name: home.lastPathComponent, path: home.path)]
        let dirs: [FileManager.SearchPathDirectory] = [
            .desktopDirectory, .documentDirectory, .downloadsDirectory,
            .picturesDirectory, .musicDirectory, .moviesDirectory,
        ]
        for dir in dirs {
            if let url = fm.urls(for: dir, in: .userDomainMask).first {
                list.append(Favorite(name: url.displayName, path: url.path))
            }
        }
        // The system's own name for the folder, in the language of the Mac.
        list.append(Favorite(name: fm.displayName(atPath: "/Applications"), path: "/Applications"))
        return list
    }

    func contains(_ url: URL) -> Bool { items.contains { $0.path == url.plainPath } }

    func add(_ url: URL) {
        let path = url.plainPath
        guard !items.contains(where: { $0.path == path }) else { return }
        items.append(Favorite(name: url.lastPathComponent.isEmpty ? path : url.lastPathComponent, path: path))
    }

    func remove(_ id: Favorite.ID) { items.removeAll { $0.id == id } }

    func rename(_ id: Favorite.ID, to name: String) {
        guard let i = items.firstIndex(where: { $0.id == id }), !name.isEmpty else { return }
        items[i].name = name
    }
}
