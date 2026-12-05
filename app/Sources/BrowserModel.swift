import AppKit
import Combine

/// One tab: a folder, its listing, selection and history.
@MainActor
final class TabModel: ObservableObject, Identifiable {
    let id = UUID()
    @Published private(set) var url: URL
    @Published private(set) var items: [FileItem] = []
    @Published private(set) var isLoading = false
    @Published private(set) var error: String?
    @Published var selection: Set<URL> = []
    @Published var sortOrder = Settings.shared.sortOrder {
        didSet {
            guard sortOrder != oldValue else { return }
            items = sortOrder.sort(items)
            // Recents keeps its own order; real folders share one remembered order.
            if !isVirtual { Settings.shared.sortOrder = sortOrder }
        }
    }
    @Published var viewMode: ViewMode
    /// Set by the app when an item should go straight into rename mode.
    @Published var renameRequest: URL?

    private var back: [URL] = []
    private var forward: [URL] = []
    private var watcher: DirectoryWatcher?
    private var loadTask: Task<Void, Never>?
    private var settingsObserver: AnyCancellable?

    var canGoBack: Bool { !back.isEmpty }
    var canGoForward: Bool { !forward.isEmpty }
    /// Recents and tag lists are not real folders (bamboo:// URLs).
    var isVirtual: Bool { VirtualLocation(url) != nil }
    var canGoUp: Bool { !isVirtual && url.path != "/" }
    var title: String { VirtualLocation(url)?.title ?? url.displayName }

    var selectedItems: [FileItem] { items.filter { selection.contains($0.url) } }
    var selectedURLs: [URL] { selectedItems.map(\.url) }

    init(url: URL) {
        self.url = url
        self.viewMode = Settings.shared.viewMode(for: url)
        if case .recents = VirtualLocation(url) { sortOrder = SortOrder(key: .lastOpened, ascending: false) }
        settingsObserver = Settings.shared.$showHidden.dropFirst().sink { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
        load()
    }

    // MARK: Navigation

    func go(to newURL: URL, recordHistory: Bool = true) {
        let target = newURL.standardizedFileURL
        guard target != url else { reload(); return }
        if recordHistory {
            back.append(url)
            forward.removeAll()
        }
        let previous = url
        url = target
        viewMode = Settings.shared.viewMode(for: target)
        if case .recents = VirtualLocation(target) {
            sortOrder = SortOrder(key: .lastOpened, ascending: false)
        } else if VirtualLocation(previous) != nil {
            sortOrder = Settings.shared.sortOrder
        }
        // Going up selects the folder we came from, like Finder and Explorer.
        selection = previous.deletingLastPathComponent().standardizedFileURL == target ? [previous] : []
        load()
    }

    func goBack() {
        guard let target = back.popLast() else { return }
        forward.append(url)
        go(to: target, recordHistory: false)
    }

    func goForward() {
        guard let target = forward.popLast() else { return }
        back.append(url)
        go(to: target, recordHistory: false)
    }

    func goUp() {
        guard canGoUp else { return }
        go(to: url.deletingLastPathComponent())
    }

    func setViewMode(_ mode: ViewMode) {
        viewMode = mode
        Settings.shared.setViewMode(mode, for: url)
    }

    /// Opens an item: folders in this tab, everything else in its default app.
    func open(_ item: FileItem) {
        if item.isBrowsable {
            go(to: item.url)
        } else {
            NSWorkspace.shared.open(item.url)
        }
    }

    func openSelection() {
        let chosen = selectedItems
        if chosen.count == 1 { open(chosen[0]); return }
        for item in chosen where !item.isBrowsable { NSWorkspace.shared.open(item.url) }
    }

    // MARK: Loading

    func reload() { load(keepSelection: true) }

    private func load(keepSelection: Bool = false) {
        loadTask?.cancel()
        let target = url
        let showHidden = Settings.shared.showHidden
        let order = sortOrder
        isLoading = true
        error = nil
        if !keepSelection { items = [] }
        // Listing runs off the main thread: a slow network share must not freeze the window.
        loadTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> Result<[FileItem], Error> in
                if let virtual = VirtualLocation(target) {
                    return .success(order.sort(virtual.items(showHidden: showHidden)))
                }
                do {
                    var options: FileManager.DirectoryEnumerationOptions = []
                    if !showHidden { options.insert(.skipsHiddenFiles) }
                    let urls = try FileManager.default.contentsOfDirectory(
                        at: target, includingPropertiesForKeys: FileItem.resourceKeys, options: options)
                    return .success(order.sort(urls.map(FileItem.init)))
                } catch {
                    return .failure(error)
                }
            }.value
            self?.finishLoad(target, result)
        }
    }

    private func finishLoad(_ target: URL, _ result: Result<[FileItem], Error>) {
        guard url == target, !Task.isCancelled else { return }
        isLoading = false
        switch result {
        case .success(let list):
            items = list
            let present = Set(list.map(\.url))
            selection = selection.filter { present.contains($0) }
        case .failure(let err):
            items = []
            error = err.localizedDescription
        }
        watch()
    }

    private func watch() {
        if isVirtual { watcher = nil; return }
        if watcher?.url == url { return }
        watcher = DirectoryWatcher(url: url) { [weak self] in self?.reload() }
    }
}

/// One side of the window: a row of tabs.
@MainActor
final class PaneModel: ObservableObject, Identifiable {
    let id = UUID()
    @Published var tabs: [TabModel]
    @Published var activeTabID: UUID

    var activeTab: TabModel { tabs.first { $0.id == activeTabID } ?? tabs[0] }

    init(url: URL) {
        let tab = TabModel(url: url)
        tabs = [tab]
        activeTabID = tab.id
    }

    func newTab(_ url: URL? = nil) {
        let tab = TabModel(url: url ?? activeTab.url)
        if let index = tabs.firstIndex(where: { $0.id == activeTabID }) {
            tabs.insert(tab, at: index + 1)
        } else {
            tabs.append(tab)
        }
        activeTabID = tab.id
    }

    /// Returns false when the last tab was asked to close (the caller closes the window).
    @discardableResult
    func closeTab(_ id: UUID? = nil) -> Bool {
        let target = id ?? activeTabID
        guard tabs.count > 1, let index = tabs.firstIndex(where: { $0.id == target }) else { return false }
        tabs.remove(at: index)
        if target == activeTabID { activeTabID = tabs[min(index, tabs.count - 1)].id }
        return true
    }

    func selectTab(offset: Int) {
        guard let index = tabs.firstIndex(where: { $0.id == activeTabID }) else { return }
        activeTabID = tabs[(index + offset + tabs.count) % tabs.count].id
    }
}

/// Everything in one window: one or two panes and which of them has focus.
@MainActor
final class WindowModel: ObservableObject {
    @Published var panes: [PaneModel]
    @Published var activePaneIndex = 0
    @Published var dualPane = false {
        didSet {
            if dualPane && panes.count == 1 {
                let pane = PaneModel(url: activeTab.url)
                forward(pane)
                panes.append(pane)
            }
            if !dualPane { activePaneIndex = 0 }
        }
    }
    @Published var showConnectSheet = false
    @Published var editingServer: Server?

    private var paneObservers: [AnyCancellable] = []

    init() {
        panes = [PaneModel(url: FileManager.default.homeDirectoryForCurrentUser)]
        forward(panes[0])
    }

    /// Tab switches inside a pane must refresh window-level UI (title, preview pane).
    private func forward(_ pane: PaneModel) {
        paneObservers.append(pane.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() })
    }

    var activePane: PaneModel { panes[dualPane ? activePaneIndex : 0] }
    var activeTab: TabModel { activePane.activeTab }

    /// The pane that is not active, when two are shown.
    var otherTab: TabModel? {
        guard dualPane, panes.count == 2 else { return nil }
        return panes[1 - activePaneIndex].activeTab
    }

    func focus(_ pane: PaneModel) {
        if let index = panes.firstIndex(where: { $0.id == pane.id }) { activePaneIndex = index }
    }

    func open(_ url: URL) { activeTab.go(to: url) }

    func switchPane() {
        guard dualPane else { return }
        activePaneIndex = 1 - activePaneIndex
    }
}

/// Watches a folder for changes and calls back (debounced) on the main thread.
final class DirectoryWatcher {
    let url: URL
    private var source: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?

    init(url: URL, onChange: @escaping @MainActor () -> Void) {
        self.url = url
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        src.setEventHandler { [weak self] in
            self?.pending?.cancel()
            let work = DispatchWorkItem { MainActor.assumeIsolated { onChange() } }
            self?.pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
    }

    deinit { source?.cancel() }
}
