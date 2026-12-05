import AppKit
import Combine

struct Favorite: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var path: String
    var url: URL { URL(fileURLWithPath: path) }
}

/// Sidebar favourites. Starts with the usual home folders; the user can change everything.
@MainActor
final class FavoritesStore: ObservableObject {
    static let shared = FavoritesStore()
    private let key = "favorites"

    @Published var items: [Favorite] { didSet { save() } }

    private init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let saved = try? JSONDecoder().decode([Favorite].self, from: data) {
            items = saved
        } else {
            items = FavoritesStore.defaults()
        }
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

    func contains(_ url: URL) -> Bool { items.contains { $0.path == url.standardizedFileURL.path } }

    func add(_ url: URL) {
        let path = url.standardizedFileURL.path
        guard !items.contains(where: { $0.path == path }) else { return }
        items.append(Favorite(name: url.lastPathComponent.isEmpty ? path : url.lastPathComponent, path: path))
    }

    func remove(_ id: Favorite.ID) { items.removeAll { $0.id == id } }

    func rename(_ id: Favorite.ID, to name: String) {
        guard let i = items.firstIndex(where: { $0.id == id }), !name.isEmpty else { return }
        items[i].name = name
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) { UserDefaults.standard.set(data, forKey: key) }
    }
}
