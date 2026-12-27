import AppKit
import SwiftUI

/// Breadcrumbs that turn into a text field on click or ⌘L, like the Windows Explorer address bar.
struct PathBar: View {
    @ObservedObject var tab: TabModel
    let window: WindowModel
    /// Redraws the crumbs when a server is renamed.
    @ObservedObject private var servers = ServerStore.shared
    /// BAM-151: redraws the crumbs (and a search's title) when a folder's real name arrives.
    @ObservedObject private var names = LocalNames.shared
    /// In the window header the toolbar draws the capsule; the bar then adds no frame of its own.
    var inToolbar = false
    @State private var editing = false
    @State private var text = ""
    @State private var selection: TextSelection?
    @State private var invalid = false
    @FocusState private var fieldFocused: Bool
    /// The field has had the keyboard focus. A focus change that arrives before it did (the menu
    /// closing, another pane taking the keys) must not close a field that has not been typed in yet.
    @State private var gotFocus = false

    var body: some View {
        HStack(spacing: 0) {
            field
            // The magnifier at the end of the path turns the bar into the search field, whose ✕ and Esc
            // turn it back.
            if inToolbar, tab.searchText == nil {
                Button { editing = false; tab.startSearch() } label: {
                    Image(systemName: "magnifyingglass").font(.system(size: HeaderBar<EmptyView>.iconSize))
                        .frame(width: 30, height: HeaderBar<EmptyView>.height).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(tab.canSearch ? .secondary : .tertiary)
                .disabled(!tab.canSearch)
                .help(tab.canSearch ? Tips.search : Tips.searchNotHere)
                .accessibilityLabel(String(localized: "Search"))
                .padding(.trailing, 3)
            }
        }
        .frame(height: inToolbar ? HeaderBar<EmptyView>.height : 26)
        .background(inToolbar && !editing ? Color.clear : Color(nsColor: .textBackgroundColor).opacity(editing ? 1 : 0.6),
                    in: RoundedRectangle(cornerRadius: inToolbar ? 13 : 6))
        .overlay(RoundedRectangle(cornerRadius: inToolbar ? 13 : 6)
            .stroke(invalid ? Color.red : (inToolbar ? Color.clear : Color.secondary.opacity(0.25))))
        .onChange(of: editing) { _, now in
            tab.isEditingPath = now
            if !now { invalid = false; gotFocus = false }
        }
        .onDisappear { tab.isEditingPath = false }
        .onReceive(NotificationCenter.default.publisher(for: .editPath)) { note in
            if (note.object as? TabModel) === tab { startEditing() }
        }
    }

    private var field: some View {
        Group {
            if tab.searchText != nil {
                SearchField(tab: tab)
            } else if editing {
                TextField("Path or smb:// address", text: $text, selection: $selection)
                    .textFieldStyle(.plain)
                    .frame(minWidth: 0, maxWidth: .infinity)
                    .focused($fieldFocused)
                    .onSubmit(submit)
                    .onExitCommand { editing = false }
                    .onChange(of: fieldFocused) { _, now in
                        if now { gotFocus = true } else if gotFocus { editing = false }
                    }
                    .onChange(of: text) { _, _ in invalid = false }
                    // After the menu or the click has finished with the keys, not in the same turn.
                    .onAppear(perform: focusField)
            } else {
                crumbs
            }
        }
        // In the header the first segment runs to the capsule's edge, so its hover tint fills it.
        .padding(.horizontal, editing || tab.searchText != nil || !inToolbar ? 8 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Linux-style breadcrumbs (Nautilus, Dolphin): a home button, then one button per folder,
    /// the current one highlighted. When the path is too long, the folders after the first one
    /// fold into a "…" menu, nearest the start first, so the first step and the folders around
    /// the current one stay readable. If even that is too long, the row scrolls so the end shows.
    private var crumbs: some View {
        let parts = components(of: tab.url)
        return GeometryReader { geo in
            ScrollView(.horizontal, showsIndicators: false) {
                crumbRow(parts, folded: Self.folded(parts, in: geo.size.width))
                    // The last arrow keeps clear of the capsule's round end, also when scrolled.
                    .padding(.trailing, 12)
                    .frame(minWidth: geo.size.width, minHeight: geo.size.height, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: startEditing)
                    .help("Click to type a path or copy the full path")
            }
            .defaultScrollAnchor(.trailing)
        }
        .contextMenu {
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(fullPath, forType: .string)
            }
            Button("Edit Path", action: startEditing)
        }
    }

    /// How many folders after the first one must fold into "…" for the crumbs to fit `width`.
    /// `parts.count - 1` folds the first one too, leaving "…" and the current folder (a narrow
    /// pane). Worked out from the text widths, not by laying out every variant, so resizing the
    /// window stays smooth. When even that is too wide, the row scrolls.
    private static func folded(_ parts: [CrumbPart], in width: CGFloat) -> Int {
        guard parts.count > 1, width > 0 else { return 0 }
        let overlap = ArrowSegment.tip - 2
        func crumb(_ index: Int) -> CGFloat {
            let part = parts[index]
            let font = NSFont.systemFont(ofSize: NSFont.systemFontSize,
                                         weight: index == parts.count - 1 ? .semibold : .regular)
            let text = (part.name as NSString).size(withAttributes: [.font: font]).width
            let lead: CGFloat = index == 0 ? 14 : ArrowSegment.tip + 7
            return ceil(text) + lead + ArrowSegment.tip + 6 + (part.symbol == nil ? 0 : 18)
        }
        let widths = parts.indices.map(crumb)
        let more = ("…" as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize)]).width
            + 2 * ArrowSegment.tip + 13
        // Room for the space the row leaves after the last segment.
        let room = width - 24
        var total = widths.reduce(0, +) - overlap * CGFloat(parts.count - 1)
        if total <= room { return 0 }
        total += more - overlap
        for folded in 1..<(parts.count - 1) {
            total -= widths[folded] - overlap
            if total <= room { return folded }
        }
        // Only "…" (now holding the first step as well) and the current folder.
        return parts.count - 1
    }

    /// The crumbs with `folded` folders after the first one replaced by "…".
    private func crumbRow(_ parts: [CrumbPart], folded: Int) -> some View {
        // Folding everything but the current folder takes the first step into "…" as well.
        // Never for a path of one step (home, a cloud drive): there is nothing to fold.
        let all = parts.count > 1 && folded >= parts.count - 1
        let hidden = all ? Array(parts[0..<(parts.count - 1)]) : folded > 0 ? Array(parts[1...folded]) : []
        let shown = Array(parts.enumerated()).filter { all ? $0.offset == parts.count - 1 : $0.offset == 0 || $0.offset > folded }
        // Arrow segments: each folder points into the next one, overlapping by the tip.
        return HStack(spacing: -ArrowSegment.tip + 2) {
            if all {
                FoldedCrumbs(parts: hidden, isFirst: true) { tab.go(to: $0.url) }
                    .zIndex(Double(parts.count))
            }
            ForEach(shown, id: \.offset) { index, part in
                Crumb(part: part, isFirst: index == 0, isCurrent: index == parts.count - 1) { tab.go(to: part.url) }
                    .zIndex(Double(parts.count - index))
                if index == 0 && !hidden.isEmpty && !all {
                    FoldedCrumbs(parts: hidden) { tab.go(to: $0.url) }
                        .zIndex(Double(parts.count - 1))
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    /// The full path, ready to copy: /Users/david/Downloads, not ~/Downloads.
    private var fullPath: String { tab.url.isFileURL ? tab.url.path : tab.url.displayPath }

    private func startEditing() {
        text = fullPath
        // All of it selected, so ⌘C copies the path and typing replaces it.
        selection = TextSelection(range: text.startIndex..<text.endIndex)
        invalid = false
        if editing {
            // Already open (⌘L again): the field is not rebuilt, so ask for the focus again
            // and keep what we know about whether it had it.
            focusField()
            return
        }
        gotFocus = false
        editing = true
        tab.isEditingPath = true
    }

    /// Focus the field one turn later. If it still has none a moment after (the window is not
    /// key), close it rather than leave a field that takes no keys and never closes.
    private func focusField() {
        DispatchQueue.main.async {
            fieldFocused = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                if editing && !gotFocus && !fieldFocused { editing = false }
            }
        }
    }

    private func submit() {
        let raw = text.trimmingCharacters(in: .whitespaces)
        if let url = URL(string: raw), url.scheme?.lowercased() == "ftps" {
            // ftps:// is not an address Bamboo browses: the dialog makes it an FTP server with TLS.
            editing = false
            window.connect(to: raw)
            return
        }
        if let url = URL(string: raw), url.isS3 || url.isFTP, let target = RemoteTarget(url) {
            editing = false
            // A saved S3 or FTP server opens at once; a new one needs its key or password and
            // settings, so the dialog asks.
            if url.password == nil, ServerStore.shared.servers.contains(where: { $0.remoteTarget?.key == target.key }) {
                tab.go(to: url.path.isEmpty ? target.url(path: "/") : url)
            } else {
                window.connect(to: raw)
            }
            return
        }
        if let url = URL(string: raw), url.isSFTP, url.host != nil, let target = RemoteTarget(url) {
            // sftp:// opens right here; ssh asks for anything it needs.
            editing = false
            // No path means the account's home folder, written ~ like in a shell.
            tab.go(to: url.path.isEmpty || url.path == "/" && !raw.hasSuffix("/") ? target.url(path: "/~") : url)
            return
        }
        if let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
           ["smb", "nfs", "https", "http", "webdav", "davs"].contains(scheme) {
            editing = false
            window.connect(to: raw)
            return
        }
        let path = (raw as NSString).expandingTildeInPath
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDir) {
            let url = URL(fileURLWithPath: path)
            if isDir.boolValue {
                tab.go(to: url)
            } else {
                tab.go(to: url.deletingLastPathComponent())
                tab.selection = [url]
            }
            editing = false
            invalid = false
        } else {
            invalid = true
            NSSound.beep()
        }
    }

    private func components(of url: URL) -> [CrumbPart] {
        // BAM-151: the structure is worked out once per folder; the names of local folders are
        // read from LocalNames at every draw (memory only), so a real name arriving shows at once.
        Self.structure(of: url).map { part in
            guard let folder = part.localFolder else { return part }
            return CrumbPart(name: LocalNames.shared.title(for: folder), url: part.url, symbol: part.symbol, localFolder: folder)
        }
    }

    /// The folders on the way to `url`, the ones the bar shows: from the home folder, a disk, a drive or a
    /// server down. The Columns view has a column for each.
    static func places(to url: URL) -> [URL] { structure(of: url).map { $0.url.normalized } }

    private static func structure(of url: URL) -> [CrumbPart] {
        if let virtual = VirtualLocation(url) {
            return [CrumbPart(name: virtual.title, url: url, symbol: virtual.symbol)]
        }
        if let target = RemoteTarget(url) {
            // A server: its name first (as saved in the sidebar), then the folders on it.
            // A phone: its name and a phone symbol, then its storages and folders.
            let name = target.scheme == "mtp" ? MTPPhones.name(target.host) : ServerStore.shared.displayName(for: url) ?? target.host
            let symbol = switch target.scheme {
            case "s3": "cloud"
            case "ftp": "network"
            case "mtp": "smartphone"
            default: "server.rack"
            }
            var list = [CrumbPart(name: name, url: target.url(path: "/"), symbol: symbol)]
            var path = ""
            for part in url.path.split(separator: "/") {
                path += "/" + part
                list.append(CrumbPart(name: String(part), url: target.url(path: path)))
            }
            return list
        }
        // Local folders: worked out once per folder. This runs on every redraw of the bar (each
        // step of a drag selection), and every folder on the way up is asked for its disk and
        // its localized name, which waits on a slow share.
        let key = url.plainURL
        if let known = Self.localParts[key] { return known }
        let home = FileManager.default.homeDirectoryForCurrentUser.plainURL
        let trash = TrashStore.shared.url.plainURL
        var list: [CrumbPart] = []
        var current = key
        while true {
            if let drive = CloudDrives.shared.drive(at: current) {
                // A cloud drive starts the path with its own name, like a disk:
                // "iCloud Drive › Documents", not "Mobile Documents › com~apple~CloudDocs › Documents".
                list.insert(CrumbPart(name: drive.name, url: current, symbol: "icloud.fill"), at: 0)
                break
            }
            if current == trash {
                // The Trash is a place of its own, as in the sidebar: "Trash", not "david › .Trash".
                list.insert(CrumbPart(name: String(localized: "Trash"), url: current, symbol: "trash.fill"), at: 0)
                break
            }
            if current == home {
                // The home folder is a house icon, like in Linux file managers.
                list.insert(CrumbPart(name: home.lastPathComponent, url: current, symbol: "house.fill"), at: 0)
                break
            }
            let isRoot = current.path == "/"
            // The kernel's mount table answers from memory; asking the file for its volume would wait on a sleeping disk.
            let isVolume = MountTable.isMountPoint(current.path)
            let symbol = isRoot ? "internaldrive.fill" : (isVolume ? "externaldrive.fill" : nil)
            // Folders show the name Finder and the sidebar show (Plocha for Desktop); a disk its own.
            // The name itself comes from LocalNames when drawn (see components(of:)); a disk keeps its own.
            list.insert(CrumbPart(name: current.lastPathComponent, url: current, symbol: symbol,
                                  localFolder: isRoot || !isVolume ? current : nil), at: 0)
            // Stop at a disk: /Volumes/home shows as "home", not "Macintosh HD › Volumes › home".
            if isRoot || isVolume { break }
            current = current.deletingLastPathComponent()
        }
        if Self.localParts.count > 200 { Self.localParts = [:] }
        Self.localParts[key] = list
        return list
    }

    private static var localParts: [URL: [CrumbPart]] = [:]
}

struct CrumbPart {
    let name: String
    let url: URL
    var symbol: String? = nil
    /// Set for a local folder whose name is looked up in LocalNames when the bar is drawn.
    var localFolder: URL? = nil
}

private struct Crumb: View {
    let part: CrumbPart
    let isFirst: Bool
    let isCurrent: Bool
    let action: () -> Void

    var body: some View {
        ArrowCrumb(name: part.name, symbol: part.symbol, help: part.url.isFileURL ? part.url.path : part.name,
                   isFirst: isFirst, isCurrent: isCurrent, action: action)
            .dropDestination(for: URL.self) { urls, _ in
                guard part.url.isFileURL else { return false }
                FileQueue.shared.copyOrMove(urls, to: part.url)
                return true
            }
    }
}

/// One arrow-shaped step of a path bar (the space map's path uses it too): the drawing and the
/// hover only, nothing about where the step leads.
struct ArrowCrumb: View {
    let name: String
    var symbol: String? = nil
    var help = ""
    let isFirst: Bool
    let isCurrent: Bool
    let action: () -> Void
    @State private var hover = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol { Image(systemName: symbol).font(.caption) }
                // Every step shows its name, home too ("house david › Downloads"), so the path reads
                // the same as on disk. (A bare house for home looked like the path was cut short.)
                // Never cut short: the home folder showed as "da…" with the bar two thirds empty.
                // A path too long for the bar folds into "…" and scrolls instead.
                Text(name).lineLimit(1).fixedSize()
            }
            .padding(.leading, isFirst ? 14 : ArrowSegment.tip + 7)
            .padding(.trailing, ArrowSegment.tip + 6)
            .frame(maxHeight: .infinity)
            .background {
                // Glass cut into arrow pieces: every folder is a tinted piece, the gap between
                // two pieces is the separator (David's pick, variant C, 2026-12-05).
                ArrowSegment(notched: !isFirst).fill(fill)
            }
            .foregroundStyle(isCurrent ? Color.primary : Color.secondary)
            .fontWeight(isCurrent ? .semibold : .regular)
            .contentShape(ArrowSegment(notched: !isFirst))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
    }

    private var fill: Color {
        if isCurrent { return Color.bambooTint.opacity(hover ? 0.36 : 0.28) }
        return ArrowSegment.pieceFill(scheme, hover: hover)
    }
}

/// The folders a long path folds away, as a "…" segment that lists them in a menu.
private struct FoldedCrumbs: View {
    let parts: [CrumbPart]
    /// At the start of the row (a narrow pane): a rounded left end, like the first folder.
    var isFirst = false
    let go: (CrumbPart) -> Void
    @State private var hover = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Menu {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                Button { go(part) } label: { Label(part.name, systemImage: part.symbol ?? "folder") }
            }
        } label: {
            Text(verbatim: "…")
                .padding(.leading, isFirst ? 14 : ArrowSegment.tip + 7)
                .padding(.trailing, ArrowSegment.tip + 6)
                .frame(maxHeight: .infinity)
                .background { ArrowSegment(notched: !isFirst).fill(ArrowSegment.pieceFill(scheme, hover: hover)) }
                .foregroundStyle(.secondary)
                .contentShape(ArrowSegment(notched: !isFirst))
        }
        .menuIndicator(.hidden)
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .onHover { hover = $0 }
        .help(String(localized: "Folders in between: \(parts.map(\.name).joined(separator: " › "))"))
        .accessibilityLabel(String(localized: "Folders in between"))
    }
}

/// One segment of the path: pointed on the right, notched on the left where the previous
/// segment's tip fits in. The first segment has a rounded left end instead.
struct ArrowSegment: Shape {
    static let tip: CGFloat = 9

    /// Fill of a folder piece. The 2 pt gap between pieces is the only separator, so the
    /// pieces must stand out from the toolbar glass: on light glass 6 % black barely showed
    /// the gap (David, 2026-12-06), hence the stronger light value.
    static func pieceFill(_ scheme: ColorScheme, hover: Bool) -> Color {
        scheme == .dark ? Color.primary.opacity(hover ? 0.13 : 0.06)
                        : Color.black.opacity(hover ? 0.17 : 0.11)
    }
    var notched = true

    func path(in rect: CGRect) -> Path {
        let t = Self.tip, r: CGFloat = 5
        var p = Path()
        if notched {
            p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        } else {
            p.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        }
        p.addLine(to: CGPoint(x: rect.maxX - t, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.maxX - t, y: rect.maxY))
        if notched {
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX + t, y: rect.midY))
        } else {
            p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
            p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r), control: CGPoint(x: rect.minX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
            p.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        }
        p.closeSubpath()
        return p
    }
}
