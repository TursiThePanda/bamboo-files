import AppKit
import SwiftUI

/// Breadcrumbs that turn into a text field on click or ⌘L, like the Windows Explorer address bar.
struct PathBar: View {
    @ObservedObject var tab: TabModel
    /// In the window header the toolbar draws the capsule; the bar then adds no frame of its own.
    var inToolbar = false
    @State private var editing = false
    @State private var text = ""
    @State private var selection: TextSelection?
    @State private var invalid = false
    @FocusState private var fieldFocused: Bool

    var body: some View {
        Group {
            if tab.searchText != nil {
                SearchField(tab: tab)
            } else if editing {
                TextField("Path or smb:// address", text: $text, selection: $selection)
                    .textFieldStyle(.plain)
                    .focused($fieldFocused)
                    .onSubmit(submit)
                    .onExitCommand { editing = false }
                    .onChange(of: fieldFocused) { _, now in if !now { editing = false } }
                    .onAppear { fieldFocused = true }
            } else {
                crumbs
            }
        }
        // In the header the first segment runs to the capsule's edge, so its hover tint fills it.
        .padding(.horizontal, editing || tab.searchText != nil || !inToolbar ? 8 : 0)
        .frame(height: inToolbar ? HeaderBar<EmptyView>.height : 26)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(inToolbar && !editing ? Color.clear : Color(nsColor: .textBackgroundColor).opacity(editing ? 1 : 0.6),
                    in: RoundedRectangle(cornerRadius: inToolbar ? 13 : 6))
        .overlay(RoundedRectangle(cornerRadius: inToolbar ? 13 : 6)
            .stroke(invalid ? Color.red : (inToolbar ? Color.clear : Color.secondary.opacity(0.25))))
        .onReceive(NotificationCenter.default.publisher(for: .editPath)) { note in
            if (note.object as? TabModel) === tab { startEditing() }
        }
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
    /// Worked out from the text widths, not by laying out every variant, so resizing the window
    /// stays smooth. When even the most folded row is too wide, the row scrolls.
    private static func folded(_ parts: [CrumbPart], in width: CGFloat) -> Int {
        guard parts.count > 2, width > 0 else { return 0 }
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
        return parts.count - 2
    }

    /// The crumbs with `folded` folders after the first one replaced by "…".
    private func crumbRow(_ parts: [CrumbPart], folded: Int) -> some View {
        let hidden = folded > 0 ? Array(parts[1...folded]) : []
        let shown = Array(parts.enumerated()).filter { $0.offset == 0 || $0.offset > folded }
        // Arrow segments: each folder points into the next one, overlapping by the tip.
        return HStack(spacing: -ArrowSegment.tip + 2) {
            ForEach(shown, id: \.offset) { index, part in
                Crumb(part: part, isFirst: index == 0, isCurrent: index == parts.count - 1) { tab.go(to: part.url) }
                    .zIndex(Double(parts.count - index))
                if index == 0 && !hidden.isEmpty {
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
        editing = true
    }

    private func submit() {
        let raw = text.trimmingCharacters(in: .whitespaces)
        if let url = URL(string: raw), url.scheme?.lowercased() == "ftps" {
            // ftps:// is not an address Bamboo browses: the dialog makes it an FTP server with TLS.
            editing = false
            ConnectRequest.open(address: raw)
            return
        }
        if let url = URL(string: raw), url.isS3 || url.isFTP, let target = RemoteTarget(url) {
            editing = false
            // A saved S3 or FTP server opens at once; a new one needs its key or password and
            // settings, so the dialog asks.
            if url.password == nil, ServerStore.shared.servers.contains(where: { $0.remoteTarget?.key == target.key }) {
                tab.go(to: url.path.isEmpty ? target.url(path: "/") : url)
            } else {
                ConnectRequest.open(address: raw)
            }
            return
        }
        if let url = URL(string: raw), url.isSFTP, url.host != nil {
            // sftp:// opens right here; ssh asks for anything it needs.
            editing = false
            // No path means the account's home folder, written ~ like in a shell.
            tab.go(to: url.path.isEmpty || url.path == "/" && !raw.hasSuffix("/") ? RemoteTarget(url)!.url(path: "/~") : url)
            return
        }
        if let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
           ["smb", "nfs", "https", "http", "webdav", "davs"].contains(scheme) {
            editing = false
            ConnectRequest.open(address: raw)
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
        if let virtual = VirtualLocation(url) {
            return [CrumbPart(name: virtual.title, url: url, symbol: virtual.symbol)]
        }
        if let target = RemoteTarget(url) {
            // A server: its name first (as saved in the sidebar), then the folders on it.
            // A phone: its name and a phone symbol, then its storages and folders.
            let saved = ServerStore.shared.servers.first { $0.remoteTarget?.key == target.key }
            let name = target.scheme == "mtp" ? MTPPhones.name(target.host) : saved?.name ?? target.host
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
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        var list: [CrumbPart] = []
        var current = url.standardizedFileURL
        while true {
            if let drive = CloudDrives.shared.drive(at: current) {
                // A cloud drive starts the path with its own name, like a disk:
                // "iCloud Drive › Documents", not "Mobile Documents › com~apple~CloudDocs › Documents".
                list.insert(CrumbPart(name: drive.name, url: current, symbol: "icloud.fill"), at: 0)
                break
            }
            if current == home {
                // The home folder is a house icon, like in Linux file managers.
                list.insert(CrumbPart(name: home.lastPathComponent, url: current, symbol: "house.fill"), at: 0)
                break
            }
            let isRoot = current.path == "/"
            let isVolume = current.volumeURL?.standardizedFileURL == current
            let symbol = isRoot ? "internaldrive.fill" : (isVolume ? "externaldrive.fill" : nil)
            list.insert(CrumbPart(name: isRoot ? current.displayName : current.lastPathComponent, url: current, symbol: symbol), at: 0)
            // Stop at a disk: /Volumes/home shows as "home", not "Macintosh HD › Volumes › home".
            if isRoot || isVolume { break }
            current = current.deletingLastPathComponent()
        }
        return list
    }
}

struct CrumbPart {
    let name: String
    let url: URL
    var symbol: String? = nil
}

private struct Crumb: View {
    let part: CrumbPart
    let isFirst: Bool
    let isCurrent: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol = part.symbol { Image(systemName: symbol).font(.caption) }
                // Every step shows its name, home too ("house david › Downloads"), so the path reads
                // the same as on disk. (A bare house for home looked like the path was cut short.)
                Text(part.name).lineLimit(1)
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
        .help(part.url.isFileURL ? part.url.path : part.name)
        .dropDestination(for: URL.self) { urls, _ in
            guard part.url.isFileURL else { return false }
            FileQueue.shared.copyOrMove(urls, to: part.url)
            return true
        }
    }


    private var fill: Color {
        if isCurrent { return Color.bambooTint.opacity(hover ? 0.36 : 0.28) }
        return Color.primary.opacity(hover ? 0.13 : 0.06)
    }
}

/// The folders a long path folds away, as a "…" segment that lists them in a menu.
private struct FoldedCrumbs: View {
    let parts: [CrumbPart]
    let go: (CrumbPart) -> Void
    @State private var hover = false

    var body: some View {
        Menu {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                Button { go(part) } label: { Label(part.name, systemImage: part.symbol ?? "folder") }
            }
        } label: {
            Text(verbatim: "…")
                .padding(.leading, ArrowSegment.tip + 7)
                .padding(.trailing, ArrowSegment.tip + 6)
                .frame(maxHeight: .infinity)
                .background { ArrowSegment().fill(Color.primary.opacity(hover ? 0.13 : 0.06)) }
                .foregroundStyle(.secondary)
                .contentShape(ArrowSegment())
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
