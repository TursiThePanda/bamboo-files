import AppKit
import Combine

/// One tab: a folder, its listing, selection and history.
@MainActor
final class TabModel: ObservableObject, Identifiable {
    let id = UUID()
    @Published private(set) var url: URL
    @Published private(set) var items: [FileItem] = []
    /// The headings of `items` while Group By is on, in order; always set together with `items`.
    private(set) var groups: [ItemGroup] = []
    @Published private(set) var isLoading = false
    @Published private(set) var error: String?
    /// macOS itself refused the folder, and Full Disk Access is off: the pane offers the settings (#24).
    private(set) var refusedByMacOS = false
    @Published var selection: Set<URL> = []
    @Published var sortOrder = Settings.shared.sortOrder {
        didSet {
            // On the way to another folder: its list is not here yet, and nobody chose this order just now.
            guard sortOrder != oldValue, !isArriving else { return }
            if folderItems.count > Self.manyItems { sortInBackground() } else {
                folderItems = sortOrder.sort(folderItems)
                rebuildShown(resort: true)
            }
            // Recents keeps its own order.
            if !isVirtual { Settings.shared.setSortOrder(sortOrder, for: url) }
        }
    }
    private var isArriving = false
    /// The order of the last real folder, for the way back from Recents, a tag or a search.
    private var realSort: SortOrder?
    @Published var viewMode: ViewMode {
        didSet { if grouping != nil, viewMode != oldValue { rebuildShown() } }
    }
    /// Group By, remembered as the view is (Settings.viewPerFolder).
    @Published private(set) var grouping: GroupKey?
    /// For the next start (WindowRestore).
    var look: WindowState.Look {
        WindowState.Look(view: viewMode.rawValue, group: grouping?.rawValue, sort: isVirtual ? realSort : sortOrder)
    }

    /// Back as it was, without making it the choice for new tabs. With a view for each folder those say it.
    func restore(_ look: WindowState.Look) {
        guard !Settings.shared.viewPerFolder else { return }
        if let mode = ViewMode(rawValue: look.view) { viewMode = mode }
        grouping = look.group.flatMap(GroupKey.init(rawValue:))
        guard let sort = look.sort else { return }
        isArriving = true
        if isVirtual { realSort = sort } else { sortOrder = sort }
        isArriving = false
    }

    /// Set by the app when an item should go straight into rename mode.
    @Published var renameRequest: URL?
    /// True while the path bar is a text field. Not published: the panes only read it to leave the keys alone.
    var isEditingPath = false
    /// The text in the search field while searching; nil when the path bar shows the path.
    @Published var searchText: String? {
        didSet {
            guard searchScope?.isRemote == true else { return }
            // The finds and the Continue belong to the text they were searched for.
            serverSearch.textChanged(to: searchText ?? "")
            rebuildShown()
        }
    }
    /// The folder a search looks in.
    private(set) var searchScope: URL?
    /// The search below the folder on a server (SFTP, FTP, S3): its finds and progress.
    let serverSearch = ServerSearch()

    /// Search works in local folders, on mounted shares and on SFTP, FTP and S3 servers (an S3 account
    /// lists buckets, which have no names to search in; a phone and the lists have no search).
    var canSearch: Bool { url.isFileURL || isSearch || canSearchServer }
    var isSearch: Bool { if case .search = VirtualLocation(url) { return true }; return false }
    var canSearchServer: Bool { url.isSFTP || url.isFTP || (url.isS3 && url.path.split(separator: "/").count >= 1) }
    /// The search field is on a server folder: typing filters this folder, Return searches below it.
    var isServerSearch: Bool { searchText != nil && searchScope?.isRemote == true }

    func startSearch() {
        guard canSearch else { return }
        if searchText == nil {
            if case .search(let text, let folder) = VirtualLocation(url) {
                searchScope = folder
                searchText = text
            } else {
                searchScope = url
                searchText = ""
            }
        }
        NotificationCenter.default.post(name: .focusSearch, object: self)
    }

    /// Shows the results for the text; typing more replaces the results instead of adding history.
    /// On a server typing only filters the folder that is open (searchText does that).
    func runSearch(_ text: String) {
        guard let scope = searchScope, !scope.isRemote else { return }
        let clean = text.trimmingCharacters(in: .whitespaces)
        if clean.isEmpty {
            if isSearch { go(to: scope, recordHistory: false, keepSearch: true) }
            return
        }
        go(to: VirtualLocation.search(clean, in: scope).url, recordHistory: !isSearch, keepSearch: true)
    }

    /// Return in the search field, or the button: a folder on a server is searched below, anything else as typed.
    func submitSearch(_ text: String) {
        if searchScope?.isRemote == true { searchServer(text) } else { runSearch(text) }
    }

    /// A saved search on a server: the folder is open and connected; the field shows the text and the
    /// search below the folder starts (a whole S3 bucket asks first, as it does for a typed search).
    func startServerSearch(_ text: String, in folder: URL) {
        searchScope = folder
        searchText = text
        NotificationCenter.default.post(name: .focusSearch, object: self)
        searchServer(text)
    }

    /// Searches the folders below the one open, on the server. A whole S3 bucket asks first.
    func searchServer(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty, let scope = searchScope, scope.isRemote else { return }
        if scope.isS3, RemoteSearch.coversWholeBucket(scope.path) {
            let ok = Alerts.confirm(String(localized: "Search the whole bucket?", comment: "Question before a search in a whole S3 bucket"),
                                    detail: String(localized: "Every file in the bucket will be listed, which takes long in a big bucket. With paid storage the listing costs a little for every 1000 files. To search less, open a folder in the bucket first.", comment: "Warning before a search in a whole S3 bucket"),
                                    button: String(localized: "Search", comment: "Button that starts the search"))
            guard ok else { return }
        }
        serverSearch.start(query: clean, scope: scope, countsPages: scope.isS3,
                           make: { ServerSearchRunner.make(scope: scope, shared: $0) },
                           confirmShared: { message in
            Alerts.confirm(String(localized: "Use the shared connection for the search?", comment: "Question when an FTP server refuses a second connection"),
                           detail: String(localized: "The server does not allow a second connection (\(message)). The search can use the connection of the panels, but then this panel and its transfers wait while the search runs.", comment: "%@ is the server's answer"),
                           button: String(localized: "Use Shared Connection", comment: "Button"))
        })
    }

    /// Esc: stops a search that runs and keeps what it found; the next Esc ends the search, also
    /// while it is still cancelling (a client that is only connecting cannot be waited for).
    func escapeSearch() {
        switch serverSearch.escapeStep {
        case .cancel: serverSearch.cancel()
        case .end: endSearch()
        }
    }

    /// Opens the folder an item of a server search lies in, with the item selected.
    func showInEnclosingFolder(_ item: FileItem) {
        go(to: item.url.deletingLastPathComponent())
        selection = [item.url]
    }

    /// The tab is closed: a search on a server must not go on.
    func close() {
        serverSearch.reset()
        loadTask?.cancel()
    }

    func endSearch() {
        serverSearch.reset()
        searchText = nil
        if isSearch, let scope = searchScope { go(to: scope) }
        searchScope = nil
    }

    /// The folder as listed; `items` is this, or its filtered part and the finds of a search below it.
    private var folderItems: [FileItem] = [] { didSet { listing += 1 } }
    /// Counts the changes of `folderItems`, so that a sort in the background does not bring back an older list.
    private var listing = 0
    /// From here on sorting is long enough to be felt (#45).
    private static let manyItems = 4000
    private var sorting: Task<Void, Never>?
    private var serverHits: [RemoteSearch.Hit] = []
    /// The finds the list shows (the bar under the list says this number).
    @Published private(set) var shownFinds = 0
    private var lastRebuild = Date.distantPast
    private var pendingRebuild: Task<Void, Never>?
    private var serverSearchObserver: AnyCancellable?
    /// A step of the history: the folder, and what was selected and where the list stood when it was left (#43).
    private struct Place {
        let url: URL
        let selection: Set<URL>
        let top: CGFloat
        let mode: ViewMode
    }
    private var back: [Place] = []
    private var forward: [Place] = []
    private var here: Place { Place(url: url, selection: selection, top: scrollMode == viewMode ? scrollTop : 0, mode: viewMode) }
    /// Where the list is scrolled to, told by the view that shows it. Not published: only the views use it.
    var scrollTop: CGFloat = 0
    var scrollMode: ViewMode?
    /// Where the list is to go once it shows its items.
    var restoreTop: CGFloat?
    /// The items on screen, told by the view.
    var visibleItems: (@MainActor () -> [URL])?
    private var watcher: DirectoryWatcher?
    private var loadTask: Task<Void, Never>?
    private var settingsObserver: AnyCancellable?
    private var remoteObserver: AnyCancellable?
    private var tagObserver: AnyCancellable?
    private var unmountObserver: AnyCancellable?
    private var dayObserver: AnyCancellable?

    var canGoBack: Bool { !back.isEmpty }
    var canGoForward: Bool { !forward.isEmpty }
    /// Recents and tag lists are not real folders (bamboo:// URLs).
    var isVirtual: Bool { VirtualLocation(url) != nil }
    var canGoUp: Bool { !isVirtual && url.path != "/" }
    /// BAM-150: a local folder's name comes from memory (LocalNames), never from the disk while drawing.
    var title: String {
        if let place = VirtualLocation(url) { return place.title }
        return url.isFileURL ? LocalNames.shared.title(for: url) : ServerStore.shared.title(for: url)
    }

    var selectedItems: [FileItem] { items.filter { selection.contains($0.url) } }
    var selectedURLs: [URL] { selectedItems.map(\.url) }

    init(url: URL) {
        self.url = url
        self.viewMode = Settings.shared.viewMode(for: url)
        self.grouping = Settings.shared.grouping(for: url)
        if case .recents = VirtualLocation(url) { sortOrder = SortOrder(key: .lastOpened, ascending: false) }
        else { sortOrder = Settings.shared.sortOrder(for: url) }
        settingsObserver = Settings.shared.$showHidden.dropFirst().sink { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
        // Server folders have no change notifications: Bamboo reloads them after its own changes.
        remoteObserver = NotificationCenter.default.publisher(for: .remoteFolderChanged).sink { [weak self] note in
            guard let folder = note.object as? URL else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                // A folder URL may or may not end in a slash; compare paths for local folders.
                let same = folder.isFileURL ? self.url.isFileURL && self.url.plainPath == folder.plainPath
                                            : self.url == folder.normalized
                if same { self.reload() }
                self.recheckHits(in: folder)
            }
        }
        // A disk or phone that is ejected or unplugged takes its folders with it: go home
        // instead of showing a folder that is gone.
        unmountObserver = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)
            .compactMap { $0.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL }
            // The same from VolumesStore, for the time NSWorkspace cannot tell (see there).
            .merge(with: NotificationCenter.default.publisher(for: .volumeGone).compactMap { $0.object as? URL })
            .sink { [weak self] volume in
                MainActor.assumeIsolated {
                    guard let self, self.url.isFileURL else { return }
                    let root = volume.plainPath
                    let path = self.url.plainPath
                    if path == root || path.hasPrefix(root + "/") {
                        self.go(to: FileManager.default.homeDirectoryForCurrentUser, recordHistory: false)
                    }
                }
            }
        // A tag change does not touch the folder, so its watcher stays quiet.
        tagObserver = NotificationCenter.default.publisher(for: .tagsChanged).sink { [weak self] note in
            let folders = note.object as? Set<URL> ?? []
            MainActor.assumeIsolated {
                guard let self else { return }
                if folders.contains(self.url) || self.isVirtual { self.reload() }
            }
        }
        // "Today" is another day after midnight.
        dayObserver = NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main).sink { [weak self] _ in
            MainActor.assumeIsolated { if self?.grouping != nil { self?.rebuildShown() } }
        }
        serverSearchObserver = serverSearch.$hits.sink { [weak self] hits in
            MainActor.assumeIsolated {
                self?.serverHits = hits
                self?.scheduleRebuild(now: hits.isEmpty)
            }
        }
        load()
    }

    // MARK: Navigation

    /// `listing`: what the folder holds, when a column shows it already: it is there at once and is read
    /// again behind it.
    func go(to newURL: URL, recordHistory: Bool = true, keepSearch: Bool = false, listing: [FileItem]? = nil) {
        let target = newURL.normalized
        // Going anywhere else from the search field ends the search.
        if !keepSearch, searchText != nil, VirtualLocation(target).map({ if case .search = $0 { return false }; return true }) ?? true {
            searchText = nil
            searchScope = nil
            serverSearch.reset()
        }
        // A search opened from outside the field (a saved search) while the field is open: the field takes its text.
        if !keepSearch, searchText != nil, case .search(let text, let folder) = VirtualLocation(target) {
            searchScope = folder
            if searchText != text { searchText = text }
        }
        guard target != url else { reload(); return }
        serverSearch.reset()
        if recordHistory {
            back.append(here)
            forward.removeAll()
        }
        let previous = url
        url = target
        scrollTop = 0
        restoreTop = nil
        if VirtualLocation(previous) == nil { realSort = sortOrder }
        isArriving = true
        var keepsSort = !Settings.shared.viewPerFolder
        if case .search = VirtualLocation(target) { keepsSort = true } else if Settings.shared.viewPerFolder {
            grouping = Settings.shared.grouping(for: target)
            // Columns shows the folders above and below in one picture: a step up or down inside it is
            // no reason to leave it or to sort it anew, whatever that folder has by itself.
            let inColumns = viewMode == .columns && VirtualLocation(previous) == nil && Self.isOnOnePath(previous, target)
            if inColumns { keepsSort = true } else { viewMode = Settings.shared.viewMode(for: target) }
        }
        // With one view for all folders the tab just keeps its own: the other pane may show another.
        if case .recents = VirtualLocation(target) {
            sortOrder = SortOrder(key: .lastOpened, ascending: false)
        } else if !keepsSort || VirtualLocation(previous) != nil {
            sortOrder = (keepsSort ? realSort : nil) ?? Settings.shared.sortOrder(for: target)
        }
        isArriving = false
        // Going up selects the folder we came from, like Finder and Explorer.
        selection = previous.deletingLastPathComponent().normalized == target ? [previous] : []
        if let listing {
            folderItems = listing
            rebuildShown()
        }
        load(keepSelection: listing != nil)
    }

    /// One of the two lies in the other.
    private static func isOnOnePath(_ a: URL, _ b: URL) -> Bool {
        guard a.scheme == b.scheme, a.host == b.host, a.port == b.port, a.user == b.user else { return false }
        let x = a.pathComponents, y = b.pathComponents
        return zip(x, y).allSatisfy { $0 == $1 }
    }

    func goBack() {
        guard let place = back.popLast() else { return }
        forward.append(here)
        go(to: place)
    }

    func goForward() {
        guard let place = forward.popLast() else { return }
        back.append(here)
        go(to: place)
    }

    private func go(to place: Place) {
        go(to: place.url, recordHistory: false)
        guard url == place.url else { return }
        if !place.selection.isEmpty { selection = place.selection }
        if viewMode == place.mode { restoreTop = place.top }
    }

    /// A tab that comes to the front again: its list goes back to where it was.
    func restorePlace(in mode: ViewMode) {
        if restoreTop == nil, scrollMode == mode, scrollTop != 0 { restoreTop = scrollTop }
    }

    func goUp() {
        guard canGoUp else { return }
        go(to: url.deletingLastPathComponent())
    }

    /// The view on screen. Columns shows folders on a path; a search, a tag and Recents have none, and a
    /// search on a server filters the one folder that is open, so they are shown in Details.
    var shownMode: ViewMode { viewMode == .columns && !canShowColumns ? .details : viewMode }
    var canShowColumns: Bool { !isVirtual && !isServerSearch }

    func selectAll() { select(Set(items.map(\.url))) }
    func selectNone() { select([]) }
    /// What was not selected is, among the items that are shown.
    func invertSelection() { select(Set(items.map(\.url)).subtracting(selection)) }
    private func select(_ urls: Set<URL>) {
        selection = urls
        QuickLook.shared.update(selectedURLs)
    }

    /// Details and Icons can draw headings; Columns and List show the plain order.
    var canShowGroups: Bool { shownMode == .details || shownMode == .icons }

    func setGrouping(_ key: GroupKey?) {
        guard key != grouping else { return }
        grouping = key
        Settings.shared.setGrouping(key, for: url)
        rebuildShown()
    }

    func setViewMode(_ mode: ViewMode) {
        viewMode = mode
        Settings.shared.setViewMode(mode, for: url)
    }

    /// Opens an item: folders in this tab, everything else in its default app
    /// (a file on a server is downloaded to Bamboo's cache first).
    func open(_ item: FileItem) {
        if item.isBrowsable {
            go(to: item.url)
        } else if !item.url.isFileURL {
            RemoteFiles.open([item])
        } else if Settings.shared.extractOnOpen && ArchiveFormat.isArchive(item.url) {
            FileQueue.shared.extract([item.url])
        } else if ImageViewer.isImage(item) {
            ImageViewer.openPicture(item, among: items)
        } else {
            NSWorkspace.shared.open(item.url)
        }
    }

    func openSelection() {
        let chosen = selectedItems
        if chosen.count == 1 { open(chosen[0]); return }
        let files = chosen.filter { !$0.isBrowsable }
        if files.contains(where: { !$0.url.isFileURL }) { RemoteFiles.open(files); return }
        // Several pictures open one viewer that steps through just them.
        let pictures = files.filter(ImageViewer.isImage)
        let viewed = pictures.filter { ImageViewer.opener(for: $0.url) == .viewer }
        if let first = viewed.first { ImageViewer.open(first, among: viewed) }
        for picture in pictures where ImageViewer.opener(for: picture.url) != .viewer { ImageViewer.openPicture(picture, among: items) }
        for item in files where !ImageViewer.isImage(item) { NSWorkspace.shared.open(item.url) }
    }

    // MARK: Loading

    func reload() { load(keepSelection: true) }
    /// A reload the user asked for (⌘R, a button, the menu): also forgets the real icons, so visible
    /// cells ask again. `reload()` stays for the watcher; it must not make icons load again and again.
    func reloadByUser() { FileIcons.forgetReal(); LocalNames.shared.forget(); reload() }

    /// The folder changed while its listing runs: it is listed once more afterwards. A new listing for
    /// every change piled them up on a slow share, and none of them ever got to show (#33).
    private var changedWhileLoading = false

    /// For the watcher. (⌘R and the app's own operations start anew: the listing may hang.)
    private func reloadAfterChange() {
        if isLoading { changedWhileLoading = true } else { reload() }
    }

    private func load(keepSelection: Bool = false) {
        changedWhileLoading = false
        loadTask?.cancel()
        let target = url
        let showHidden = Settings.shared.showHidden
        let order = sortOrder
        isLoading = true
        error = nil
        if !keepSelection { folderItems = []; groups = []; items = [] }
        // Listing runs off the main thread: a slow network share must not freeze the window.
        loadTask = Task { [weak self] in
            // On a Dispatch thread, and a listing of a phone gives up its place when the tab goes elsewhere:
            // each one that waited for a copy to end held a thread of the cooperative pool, until no
            // folder at all could load (#8).
            let work: @Sendable (@escaping @Sendable () -> Bool) -> Result<[FileItem], Error> = { cancelled in
                FolderListing.read(target, showHidden: showHidden, order: order, cancelled: cancelled)
            }
            // Through the volume's line: reloading a folder on a share that does not answer must not
            // take one more thread each time (#101).
            var place = target
            if case .search(_, let folder)? = VirtualLocation(target) { place = folder }
            guard let result = try? await VolumeGate.shared.run(on: place, .listing, stoppable: work) else { return }
            self?.finishLoad(target, result, order: order)
        }
    }

    private func finishLoad(_ target: URL, _ result: Result<[FileItem], Error>, order: SortOrder) {
        guard url == target, !Task.isCancelled else { return }
        if case .failure(let home as FolderListing.HomeResolved) = result {
            url = home.url.normalized
            load()
            return
        }
        isLoading = false
        switch result {
        case .success(let list):
            // load() has sorted it, by the order at its start: a click on a column since then counts (#36).
            let sorted = order == sortOrder
            folderItems = sorted || list.count > Self.manyItems ? list : sortOrder.sort(list)
            rebuildShown()
            if !sorted, list.count > Self.manyItems { sortInBackground() }
        case .failure(let err):
            folderItems = []
            groups = []
            items = []
            // The privacy rules answer EPERM; a folder of another account answers EACCES, which no setting opens.
            refusedByMacOS = target.isFileURL && ((err as NSError).userInfo[NSUnderlyingErrorKey] as? NSError)?.code == Int(EPERM)
                && !FileAccess.hasFullDiskAccess
            error = err.localizedDescription
        }
        watch()
        if changedWhileLoading {
            changedWhileLoading = false
            // Not at once: a folder that changes all the time would be listed without a pause.
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                guard let self, self.url == target else { return }
                self.reloadAfterChange()
            }
        }
    }

    /// Sorts a large folder off the main thread; the list stays as it is until that is done.
    private func sortInBackground() {
        sorting?.cancel()
        let order = sortOrder, list = folderItems, listing = listing
        sorting = Task { [weak self] in
            guard let sorted = try? await offMain({ order.sort(list) }), !Task.isCancelled, let self, self.sortOrder == order else { return }
            // Another listing came meanwhile.
            guard self.listing == listing else { self.sortInBackground(); return }
            self.folderItems = sorted
            self.rebuildShown(resort: self.isServerSearch)
        }
    }

    /// The folder's watcher hears of files that come and go, not of one that grows: size and date of the
    /// rows on screen are read again (#44). Their order stays. On a share only files that changed in the last
    /// ten minutes are asked about, so that a server or its disks can sleep; phones are left alone.
    func refreshVisible() async {
        guard url.isFileURL, !isLoading, !Phones.contains(url), let shown = visibleItems?().prefix(300), !shown.isEmpty else { return }
        let wanted = Set(shown), folder = url
        let known = items.filter { wanted.contains($0.url) && $0.url.isFileURL }
        let changed = (try? await VolumeGate.shared.run(on: folder) { () -> [URL: FileItem] in
            let mounts = MountTable.entries()
            var out: [URL: FileItem] = [:]
            for item in known {
                let path = item.url.path
                let mount = mounts.keys.filter { $0 == "/" || path == $0 || path.hasPrefix($0 + "/") }.max { $0.count < $1.count }
                let isLocal = mount.flatMap { mounts[$0] }?.from.hasPrefix("/dev/") == true
                if !isLocal, abs((item.modified ?? .distantPast).timeIntervalSinceNow) > 600 { continue }
                var st = stat()
                guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) != S_IFLNK else { continue }
                let date = Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1e9
                let same = abs((item.modified?.timeIntervalSince1970 ?? 0) - date) < 0.001 && (item.size == nil || item.size == Int64(st.st_size))
                if same { continue }
                // A new address: the values of the old one are kept with it.
                var fresh = FileItem(url: URL(fileURLWithPath: path, isDirectory: item.isDirectory), as: item.url)
                fresh.lastOpened = item.lastOpened
                out[item.url] = fresh
            }
            return out
        }) ?? [:]
        guard !changed.isEmpty, url == folder, !isLoading else { return }
        folderItems = folderItems.map { changed[$0.url] ?? $0 }
        items = items.map { changed[$0.url] ?? $0 }
    }

    /// A batch of finds redraws the list at most five times a second, and the last one always shows:
    /// filtering and sorting a big folder after every batch would freeze the window.
    private func scheduleRebuild(now: Bool) {
        let wait = 0.2 - Date().timeIntervalSince(lastRebuild)
        if now || wait <= 0 {
            pendingRebuild?.cancel()
            pendingRebuild = nil
            rebuildShown()
            return
        }
        guard pendingRebuild == nil else { return }
        pendingRebuild = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self else { return }
            self.pendingRebuild = nil
            self.rebuildShown()
        }
    }

    /// What the list shows: the folder, and while a search runs on a server only the names that match
    /// the text, with the finds from the folders below. A find that lies in the folder itself is that item.
    /// `folderItems` is sorted already (load, or the sort order), so only a list that got finds added
    /// is sorted again, or when `resort` says so.
    private func rebuildShown(resort: Bool = false) {
        lastRebuild = Date()
        var list = folderItems
        var added = false
        var finds = 0
        if isServerSearch, let scope = searchScope {
            let query = (searchText ?? "").trimmingCharacters(in: .whitespaces)
            list = query.isEmpty ? list : list.filter { RemoteSearch.matches($0.name, query: query) }
            if !query.isEmpty, let target = RemoteTarget(scope) {
                let scopePath = scope.path.isEmpty ? "/" : scope.path
                let shown = ServerSearch.shownHits(serverHits, scope: scopePath, text: query, showHidden: Settings.shared.showHidden)
                finds = shown.count
                var seen = Set(list.map(\.url))
                for hit in shown {
                    let parent = ServerSearch.parent(of: hit.path)
                    var item = FileItem(remote: target.url(path: parent).normalized.appendingPathComponent(hit.entry.name), entry: hit.entry)
                    guard seen.insert(item.url).inserted else { continue }
                    item.foundIn = ServerSearch.relativePath(parent, below: scopePath)
                    list.append(item)
                    added = true
                }
            }
        }
        shownFinds = finds
        if resort || added { list = sortOrder.sort(list) }
        var headings: [ItemGroup] = []
        if let grouping, canShowGroups {
            (list, headings) = Grouper(grouping, tagOrder: TagStore.shared.tags.map(\.name)).split(list) {
                GroupFacts(isFolder: $0.isBrowsable, kind: $0.kind, modified: $0.modified, created: $0.created, added: $0.added, size: $0.size, tags: $0.tags)
            }
        }
        groups = headings
        items = list
        let present = Set(items.map(\.url))
        selection = selection.filter { present.contains($0) }
    }

    /// Something was renamed or deleted in a folder that holds finds: they are read again from it,
    /// if that folder is on the server the search runs on and the same search still runs afterwards.
    private func recheckHits(in folder: URL) {
        guard folder.isRemote, let searchScope = serverSearch.scope, ServerSearch.sameServer(folder, searchScope) else { return }
        let path = folder.normalized.path
        let below = path.hasSuffix("/") ? path : path + "/"
        guard serverSearch.hits.contains(where: { ServerSearch.parent(of: $0.path) == path || $0.path.hasPrefix(below) }) else { return }
        let query = serverSearch.query
        let generation = serverSearch.generation
        Task { [weak self] in
            let entries = try? await offMainBlocking { try RemoteSessions.client(for: folder).list(path) }
            guard let self, let entries else { return }
            let base = path.hasSuffix("/") ? path : path + "/"
            let fresh = entries.filter { RemoteSearch.matches($0.name, query: query) && RemoteName.isSafe($0.name) }
                .map { RemoteSearch.Hit(path: base + $0.name, entry: $0) }
            self.serverSearch.replaceHits(inFolder: path, with: fresh, names: Set(entries.map(\.name)), ifGeneration: generation)
        }
    }

    private func watch() {
        if isVirtual || !url.isFileURL { watcher = nil; return }
        let lost = watcher?.url == url
        // A folder that was deleted or renamed is watched by nobody any more, whatever has its name now (#32).
        if lost, watcher?.isDead == false { return }
        watcher = DirectoryWatcher(url: url, again: lost) { [weak self] in self?.reloadAfterChange() }
    }
}

/// Reads a folder, on this Mac or on a server, sorted. Never on the main thread.
enum FolderListing {
    /// Not an error: the address had ~ in it, and this is where it really is.
    struct HomeResolved: Error { let url: URL }

    static func read(_ target: URL, showHidden: Bool, order: SortOrder, cancelled: @escaping @Sendable () -> Bool) -> Result<[FileItem], Error> {
        if let virtual = VirtualLocation(target) {
            return .success(order.sort(virtual.items(showHidden: showHidden, cancelled: cancelled)))
        }
        if target.isRemote {
            do {
                let client = try RemoteSessions.client(for: target)
                // sftp://host/~ and sftp://host/~/folder: the account's home folder.
                if let sftp = client as? SFTPClient, target.path == "/~" || target.path.hasPrefix("/~/") {
                    let home = try sftp.realPath(".")
                    let rest = String(target.path.dropFirst(2))
                    return .failure(HomeResolved(url: RemoteTarget(target)!.url(path: home + rest)))
                }
                let entries = try (client as? MTPClient)?.list(target.path, cancelled: cancelled) ?? client.list(target.path)
                let items = entries.filter { showHidden || !$0.name.hasPrefix(".") }
                    .map { FileItem(remote: target.appendingPathComponent($0.name), entry: $0) }
                return .success(order.sort(items))
            } catch {
                return .failure(error)
            }
        }
        do {
            var options: FileManager.DirectoryEnumerationOptions = []
            if !showHidden { options.insert(.skipsHiddenFiles) }
            let urls = try FileManager.default.contentsOfDirectory(
                at: target, includingPropertiesForKeys: FileItem.resourceKeys, options: options)
            return .success(order.sort(urls.map { FileItem(url: $0) }))
        } catch {
            return .failure(error)
        }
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
        tabs[index].close()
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
    /// Set when the window closes: the model outlives it, with its panes and tabs.
    var isClosed = false
    /// The window that shows this model (NavigationGestures.register).
    weak var shownIn: NSWindow?
    /// A sheet is open over the window. The menus are told through this; a command that runs asks `unlessSheet`.
    @Published var hasSheet = false
    /// The model for a command that acts on the files and tabs, nil while a sheet is open over them.
    /// Asked when the command runs: a menu can still hold what it was made with.
    var unlessSheet: WindowModel? { shownIn?.attachedSheet == nil ? self : nil }
    @Published var showConnectSheet = false
    @Published var batchRename: BatchRenameRequest?
    @Published var editingServer: Server?
    /// The address the connect dialog opens with (typed into this window's path bar).
    @Published var connectAddress: String?

    /// The dialog for a new server, empty or with an address. It clears both when it closes.
    func connect(to address: String? = nil) {
        editingServer = nil
        connectAddress = address
        showConnectSheet = true
    }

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

    /// The panes and tabs, to bring the window back after a quit (WindowRestore).
    var state: WindowState {
        WindowState(panes: panes.map { pane in
            WindowState.Pane(tabs: pane.tabs.map { WindowState.address(of: $0.url) },
                             active: pane.tabs.firstIndex { $0.id == pane.activeTabID } ?? 0,
                             looks: pane.tabs.map(\.look))
        }, activePane: activePaneIndex, dualPane: dualPane)
    }

    /// Replaces the panes with saved ones. Tabs whose folder is gone are left out; a pane
    /// left with none keeps its default.
    func restore(_ state: WindowState) {
        var restored: [PaneModel] = []
        for saved in state.panes.prefix(2) {
            var tabs: [TabModel] = []
            var active: TabModel?
            for (index, address) in saved.tabs.enumerated() {
                guard let url = WindowState.url(from: address) else { continue }
                let tab = TabModel(url: url)
                if let looks = saved.looks, looks.indices.contains(index) { tab.restore(looks[index]) }
                tabs.append(tab)
                if index <= saved.active { active = tab }
            }
            guard let first = tabs.first else { continue }
            let pane = PaneModel(url: first.url)
            pane.tabs = tabs
            pane.activeTabID = (active ?? first).id
            restored.append(pane)
        }
        guard !restored.isEmpty else { return }
        paneObservers.removeAll()
        panes = restored
        restored.forEach(forward)
        dualPane = state.dualPane
        activePaneIndex = dualPane ? min(max(state.activePane, 0), panes.count - 1) : 0
    }
}

/// Watches a folder for changes and calls back (debounced) on the main thread.
///
/// A folder on a phone gets no change events, so it is listed again every few seconds and
/// reported when its names differ. Droidmount's file system answers that from its cache, so
/// the phone is not asked each time.
///
/// Unchecked Sendable: the folder is opened on a background queue, which hands the descriptor
/// back to the main thread; the watcher's own state is only touched there.
final class DirectoryWatcher: @unchecked Sendable {
    let url: URL
    private var source: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?
    /// The first change that has not been told yet.
    private var waitingSince: Date?
    private var timer: DispatchSourceTimer?
    /// The folder it was opened on is gone, or lies somewhere else now: this watcher hears nothing more.
    @MainActor private(set) var isDead = false

    /// `again`: the one before it died. What came into the folder between the listing and this
    /// watcher was told to nobody, so it says "changed" once as soon as it watches.
    @MainActor
    init(url: URL, again: Bool = false, onChange: @escaping @MainActor @Sendable () -> Void) {
        self.url = url
        if Phones.contains(url) {
            let path = url.path
            let names = { Set((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []) }
            let queue = DispatchQueue(label: "Bamboo.PhoneFolder")
            let timer = DispatchSource.makeTimerSource(queue: queue)
            nonisolated(unsafe) var last: Set<String>?
            timer.schedule(deadline: .now() + 3, repeating: 3, leeway: .seconds(1))
            timer.setEventHandler {
                let now = names()
                defer { last = now }
                guard let before = last, before != now else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { onChange() } }
            }
            timer.resume()
            self.timer = timer
            return
        }
        // Opened off the main thread: on a share that has just gone away open() waits for the
        // server, and the watcher is made on the main thread right after a listing.
        let install: @MainActor @Sendable (Int32) -> Void = { [weak self] fd in
            // The tab moved on in the meantime.
            guard let self else { close(fd); return }
            let src = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
            src.setEventHandler { [weak self] in
                if !src.data.isDisjoint(with: [.delete, .rename]) { MainActor.assumeIsolated { self?.isDead = true } }
                guard let self else { return }
                // A quarter of a second after the last change, but a second after the first at the
                // latest: a folder that is written to all the time never refreshed (#33).
                let since = self.waitingSince ?? Date()
                self.waitingSince = since
                self.pending?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    self?.waitingSince = nil
                    MainActor.assumeIsolated { onChange() }
                }
                self.pending = work
                DispatchQueue.main.asyncAfter(deadline: .now() + max(0, min(0.25, 1 + since.timeIntervalSinceNow)), execute: work)
            }
            src.setCancelHandler { close(fd) }
            src.resume()
            self.source = src
        }
        openFolder(first: !again, install: install, onChange: onChange)
    }

    /// Opens the folder, or waits until there is one: a build deletes its folder and makes it again a
    /// while later. Asked every two seconds, only while the tab shows this place.
    private func openFolder(first: Bool, install: @escaping @MainActor @Sendable (Int32) -> Void,
                            onChange: @escaping @MainActor @Sendable () -> Void) {
        let path = url.path
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let fd = open(path, O_EVTONLY)
            let missing = fd < 0 && errno == ENOENT
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if fd >= 0 {
                        install(fd)
                        if self != nil, !first { onChange() }
                    } else if missing {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                            self?.openFolder(first: false, install: install, onChange: onChange)
                        }
                    } else {
                        self?.isDead = true
                    }
                }
            }
        }
    }

    deinit {
        source?.cancel()
        timer?.cancel()
    }
}
