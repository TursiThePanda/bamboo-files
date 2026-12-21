import SwiftUI

/// Bamboo > Settings… (⌘,).
struct SettingsView: View {
    /// Settings opens on the pane last looked at (Apple's guidelines).
    @AppStorage("settingsPane") private var pane = "general"
    @State private var metrics: PaneMetrics?

    static let width: CGFloat = 460
    /// The shortest window: the tab bar and the shortest pane, not cut off.
    static let minHeight: CGFloat = 260

    var body: some View {
        TabView(selection: $pane) {
            tab("general", "General", "gearshape") { GeneralSettings() }
            tab("view", "View", "eye") { ViewSettings() }
            tab("sidebar", "Sidebar", "sidebar.left") { SidebarSettings() }
            tab("tags", "Tags", "tag") { TagSettings() }
            tab("servers", "Servers", "server.rack") { ServersPane() }
            tab("archives", "Archives", "archivebox") { ArchiveSettings() }
            tab("phones", "Phones", "smartphone") { PhonesPane() }
        }
        // Panes that were renamed or merged: the last pane looked at may be an old name.
        .onAppear { pane = Self.current(pane) }
        // The window follows the selected pane like Finder's. SwiftUI did not resize it by itself,
        // so SettingsWindowSizer sets the size on the NSWindow.
        .frame(width: Self.width)
        .frame(minHeight: Self.minHeight, maxHeight: .infinity)
        .background(SettingsWindowSizer(metrics: metrics?.pane == pane ? metrics : nil))
    }

    /// The pane a stored name opens: Network went into Servers, Header and Appearance into View.
    static func current(_ stored: String) -> String {
        switch stored {
        case "network": return "servers"
        case "header", "appearance": return "view"
        case "general", "view", "sidebar", "tags", "servers", "archives", "phones": return stored
        default: return "general"
        }
    }

    private func tab<Content: View>(_ tag: String, _ title: LocalizedStringKey, _ symbol: String,
                                    @ViewBuilder content: () -> Content) -> some View {
        SettingsPane(tag: tag, content: content) { metrics = $0 }
            .tabItem { Label(title, systemImage: symbol) }
            .tag(tag)
    }
}

/// How tall a pane wants to be, and how tall the area it is shown in is now.
struct PaneMetrics: Equatable {
    var pane: String
    var content: CGFloat
    var viewport: CGFloat
}

/// A pane scrolls when it is longer than the window can be; the scroller stays visible so that it is seen.
private struct SettingsPane<Content: View>: View {
    let tag: String
    let content: Content
    let report: (PaneMetrics) -> Void
    @State private var contentHeight: CGFloat = 0
    @State private var viewportHeight: CGFloat = 0

    init(tag: String, @ViewBuilder content: () -> Content, report: @escaping (PaneMetrics) -> Void) {
        self.tag = tag
        self.content = content()
        self.report = report
    }

    var body: some View {
        ScrollView {
            content
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { proxy in
                    Color.clear.onAppear { contentHeight = proxy.size.height }
                        .onChange(of: proxy.size.height) { _, height in contentHeight = height }
                })
        }
        .scrollIndicators(.visible)
        .background(GeometryReader { proxy in
            Color.clear.onAppear { viewportHeight = proxy.size.height }
                .onChange(of: proxy.size.height) { _, height in viewportHeight = height }
        })
        .onChange(of: contentHeight) { publish() }
        .onChange(of: viewportHeight) { publish() }
        .onAppear { publish() }
    }

    private func publish() {
        guard contentHeight > 0, viewportHeight > 0 else { return }
        report(PaneMetrics(pane: tag, content: contentHeight, viewport: viewportHeight))
    }
}

/// Sets the Settings window's height to the pane's: the pane's content plus the tab bar around it
/// (measured once, at rest), so the result does not depend on the window's current height. The window
/// keeps its top edge and stays on the screen (visibleFrame, so not under the menu bar or the Dock).
/// What is longer scrolls.
private struct SettingsWindowSizer: NSViewRepresentable {
    let metrics: PaneMetrics?

    func makeNSView(context: Context) -> SizerView { SizerView() }

    func updateNSView(_ view: SizerView, context: Context) {
        view.apply(metrics)
    }

    final class SizerView: NSView {
        private var sized = false
        private var latest: PaneMetrics?
        /// The window's content height minus the pane's viewport: the tab bar. Locked in once it has settled.
        private var chrome: CGFloat?
        private var pendingChrome: CGFloat?
        private var retries = 0
        private var animatingUntil = Date.distantPast

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            // The user does not stretch it; the pane decides the height, like Finder's.
            window.styleMask.remove(.resizable)
            guard !sized else { return }
            // Hidden until the first size is set, so the window does not open at a wrong height and jump.
            window.alphaValue = 0
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self, weak window] in
                if self?.sized != true { window?.alphaValue = 1 }
            }
            // The size may have arrived before the view was in the window.
            apply(latest)
        }

        func apply(_ metrics: PaneMetrics?) {
            if let metrics { latest = metrics }
            guard let metrics, let window else { return }
            let current = window.contentRect(forFrameRect: window.frame)
            // What is around the pane is the same for every pane and does not change; the height wanted
            // is the pane's content plus that, whatever the window's height or the viewport is now.
            if chrome == nil { measureChrome(window, current.height - metrics.viewport) }
            // Not settled yet: the window and the viewport may not come from the same layout.
            guard chrome != nil else { return }
            let wanted = metrics.content + (chrome ?? 0)
            let visible = (window.screen ?? NSScreen.main)?.visibleFrame
            let ceiling = visible.map {
                window.contentRect(forFrameRect: NSRect(x: 0, y: 0, width: window.frame.width, height: $0.height)).height
            } ?? .greatestFiniteMagnitude
            let height = min(max(wanted, SettingsView.minHeight), max(ceiling, SettingsView.minHeight))
            defer { window.alphaValue = 1; sized = true }
            guard abs(height - current.height) >= 1 else { return }
            var frame = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: current.width, height: height))
            frame.origin.x = window.frame.origin.x
            frame.origin.y = window.frame.maxY - frame.height
            if let visible {
                if frame.maxY > visible.maxY { frame.origin.y = visible.maxY - frame.height }
                if frame.minY < visible.minY { frame.origin.y = visible.minY }
            }
            let animate = sized && window.isVisible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            if animate { animatingUntil = Date().addingTimeInterval(window.animationResizeTime(frame) + 0.1) }
            window.setFrame(frame, display: true, animate: animate)
        }

        /// The tab bar is locked in only when the window is at rest and two measurements in a row agree:
        /// the first apply can come while the window and the pane's viewport are still from different
        /// layouts, and a wrong value would stay wrong. A nonsense value (negative, or taller than any
        /// tab bar) is dropped. Until it is locked in, the measurement is repeated shortly.
        private func measureChrome(_ window: NSWindow, _ candidate: CGFloat) {
            let atRest = Date() >= animatingUntil
            let sane = candidate > 0 && candidate < 300
            if atRest, sane, let previous = pendingChrome, abs(previous - candidate) < 0.5 {
                chrome = candidate
                return
            }
            pendingChrome = atRest && sane ? candidate : nil
            guard retries < 40 else { return }
            retries += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self, self.chrome == nil else { return }
                self.apply(self.latest)
            }
        }
    }
}

private struct GeneralSettings: View {
    @ObservedObject private var settings = Settings.shared
    @State private var replacesFinder = DefaultFileViewer.isOn
    @ObservedObject private var tint = IconTint.shared
    /// Looked up once when Settings opens. As computed values they ran on every redraw (each
    /// step of the icon size sliders): LaunchServices queries and every terminal's Info.plist.
    @State private var systemPictureApp = ImageViewer.systemPictureApp
    @State private var pictureApps = ImageViewer.pictureApps
    @State private var terminals = Terminals.installed

    /// A round colour sample for the menu (menus show images, not SwiftUI shapes).
    static func swatch(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5)).fill()
            return true
        }
    }

    var body: some View {
        Form {
            LanguageSettings()
            Section("Opening") {
                if DefaultFileViewer.isAvailable {
                    Toggle("Open “Show in Finder” in Bamboo Files", isOn: $replacesFinder)
                        .onChange(of: replacesFinder) { _, on in
                            guard on != DefaultFileViewer.isOn else { return }
                            DefaultFileViewer.set(on)
                        }
                    Text("“Show in Finder” in other apps opens Bamboo Files. Apps that are already open switch after they restart. Folders opened from the Dock, Spotlight or other apps stay in Finder, because macOS does not let any app take them over.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                // A noun label with nominative values: "Open pictures in" + an option made a sentence
                // that only worked in English.
                Picker("Picture viewer", selection: $settings.imageApp) {
                    Text(verbatim: "Bamboo Files").tag("bamboo")
                    Text("Default app (\(systemPictureApp))").tag("system")
                    Divider()
                    ForEach(pictureApps, id: \.path) { app in
                        Label { Text(app.displayName) } icon: { Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)) }.tag(app.path)
                    }
                }
                Picker("Open in Terminal uses", selection: $settings.terminalApp) {
                    ForEach(terminals) { app in
                        Label { Text(app.name) } icon: { Image(nsImage: app.icon) }.tag(app.id)
                    }
                }
                .help("⇧⌘T opens the folder in a new terminal window. On an SFTP server it opens ssh to the server, already in that folder.")
            }
            FileAccessSettings()
            UpdateSettings()
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
    }
}

/// Settings > View: what the windows show and how, and the header's buttons.
private struct ViewSettings: View {
    @ObservedObject private var settings = Settings.shared

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Picker("Highlight colour", selection: $settings.appColor) {
                    ForEach(AppColor.allCases) { choice in
                        Label {
                            Text(choice.title)
                        } icon: {
                            Image(nsImage: GeneralSettings.swatch(choice.color))
                        }
                        .tag(choice.rawValue)
                    }
                }
                Picker("New folders open in", selection: $settings.defaultViewMode) {
                    ForEach(ViewMode.allCases) { Text($0.title).tag($0) }
                }
                LabeledContent("Icon size in Details") {
                    Slider(value: $settings.listIconSize, in: Settings.listIconRange, step: 4)
                }
                LabeledContent("Icon size in Icons") {
                    Slider(value: $settings.gridIconSize, in: Settings.gridIconRange, step: 16)
                }
                Text("Pinch on the trackpad or choose View > Bigger Icons or Smaller Icons to change the icon size of the view you are in.")
                    .font(.callout).foregroundStyle(.secondary)
                Toggle("Show hidden files", isOn: $settings.showHidden)
                Toggle("Show recent dates as Today and Yesterday", isOn: $settings.relativeDates)
                Text("Off: every date in the list is written the same way, so the dates line up.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            HeaderSettings()
        }
    }
}

/// Settings > Servers: the saved servers and groups, and what happens to server files.
private struct ServersPane: View {
    var body: some View {
        VStack(spacing: 0) {
            ServerSettings()
            ServerTransferSettings()
        }
    }
}

/// Settings > Phones. Never empty: the phone thumbnails are there with or without macFUSE.
private struct PhonesPane: View {
    var body: some View {
        Form {
            PhoneSettings()
            PhoneThumbnailSettings()
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
    }
}

/// Settings > General > Updates.
private struct UpdateSettings: View {
    @ObservedObject private var updater = Updater.shared

    var body: some View {
        Section("Updates") {
            Toggle("Check for updates once a day", isOn: Binding(
                get: { updater.checksAutomatically }, set: { updater.checksAutomatically = $0 }))
                .disabled(!updater.isConfigured)
            Toggle("Download and install updates without asking", isOn: Binding(
                get: { updater.installsAutomatically }, set: { updater.installsAutomatically = $0 }))
                .disabled(!updater.checksAutomatically || !updater.isConfigured)
            LabeledContent("Version \(updater.version)") {
                Button("Check Now") { updater.checkForUpdates() }
                    .disabled(!updater.canCheck || !updater.isConfigured)
            }
            Text(status).font(.callout).foregroundStyle(.secondary)
        }
    }

    private var status: String {
        guard updater.isConfigured else { return String(localized: "This build was made without the update key, so it cannot update itself.") }
        guard let date = updater.lastCheck else { return String(localized: "Not checked yet. Updates come from the releases on GitHub and must carry Bamboo's signature.") }
        return String(localized: "Last checked \(date.formatted(.relative(presentation: .named))). An update installs when you quit Bamboo Files, or at once if you choose so.", comment: "The placeholder is a relative date, e.g. yesterday or 2 hours ago.")
    }
}

private struct ArchiveSettings: View {
    @ObservedObject private var settings = Settings.shared

    var body: some View {
        Form {
            Picker("Compress makes", selection: $settings.archiveFormat) {
                ForEach(ArchiveFormat.allCases) { Text($0.title).tag($0.rawValue) }
            }
            Text("ZIP keeps macOS details (tags, extended attributes) and opens everywhere. 7z and tar.xz are the smallest. The other formats are always in the Compress As menu, and Compress… adds a password and splitting into parts.")
                .font(.callout).foregroundStyle(.secondary)
            Toggle("Double-click on an archive extracts it", isOn: $settings.extractOnOpen)
            Toggle("Move the archive to the Trash after extracting", isOn: $settings.trashArchiveAfterExtract)
            Section("Passwords") {
                Toggle("Encrypt file names in 7z archives", isOn: $settings.encryptArchiveNames)
                Toggle("Remember archive passwords in the Keychain", isOn: $settings.rememberArchivePasswords)
                Text("Saved passwords are tried first when an encrypted archive is extracted.")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Forget Saved Passwords") { ArchivePasswords.forgetAll() }
            }
            Text("Bamboo extracts ZIP, tar (gz, bz2, xz), 7z, RAR, xar and cpio, encrypted ones and split ones (open the .001 part). 7z, RAR and passwords go through the bundled 7-Zip. An archive with one item inside gives that item; several items go into a folder named after the archive.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
    }
}

/// Settings > Servers > Server files and S3.
private struct ServerTransferSettings: View {
    @ObservedObject private var settings = Settings.shared

    var body: some View {
        Form {
            Section("Server files") {
                Toggle("Upload a server file again each time it is saved", isOn: $settings.uploadEditedFiles)
                Text("A file opened from SFTP, FTP or S3 is edited in a local copy. When the app you edit it in saves it, Bamboo sends it back to the server. If the file changed on the server since you opened it, Bamboo asks first.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("S3") {
                Picker("Upload in parts of", selection: $settings.s3PartMB) {
                    ForEach([8, 16, 32, 64, 128, 256, 512], id: \.self) { Text("\($0) MB").tag($0) }
                }
                Picker("Storage class", selection: $settings.s3StorageClass) {
                    Text("Standard").tag("STANDARD")
                    Text("Standard, infrequent access").tag("STANDARD_IA")
                    Text("One zone, infrequent access").tag("ONEZONE_IA")
                    Text("Intelligent tiering").tag("INTELLIGENT_TIERING")
                    Text("Glacier instant retrieval").tag("GLACIER_IR")
                    Text("Reduced redundancy").tag("REDUCED_REDUNDANCY")
                }
                Text("Files larger than one part go up in parts, so a failed part is sent again on its own. Storage classes other than Standard are mainly for Amazon S3; MinIO, RustFS and Garage store every class the same way.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
    }
}

private struct SidebarSettings: View {
    @ObservedObject private var settings = Settings.shared

    var body: some View {
        Form {
            Section("Show in the sidebar") {
                ForEach(SidebarSection.allCases) { section in
                    Toggle(section.title, isOn: Binding(
                        get: { settings.shows(section) },
                        set: { on in
                            if on { settings.hiddenSections.remove(section.rawValue) } else { settings.hiddenSections.insert(section.rawValue) }
                        }))
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
    }
}

/// Which buttons sit in the one-pane header and in what order; the ≡ menu always has all of them.
private struct HeaderSettings: View {
    @ObservedObject private var settings = Settings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Buttons in the header").font(.headline)
            List {
                ForEach(settings.headerButtons) { button in
                    row(button, on: true)
                }
                .onMove { settings.headerButtons.move(fromOffsets: $0, toOffset: $1) }
                ForEach(HeaderButton.allCases.filter { !settings.headerButtons.contains($0) }) { button in
                    row(button, on: false)
                }
            }
            .listStyle(.bordered)
            .alternatingRowBackgrounds()
            .frame(height: 250)
            Text("Drag the ticked buttons to change their order. Everything is also in the ≡ menu at the end of the header. With two panes only the ≡ menu is shown.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Restore Defaults") { settings.headerButtons = HeaderButton.standard }
            }
        }
        .padding(20)
    }

    private func row(_ button: HeaderButton, on: Bool) -> some View {
        Toggle(isOn: Binding(
            get: { on },
            set: { now in
                if now { settings.headerButtons.append(button) } else { settings.headerButtons.removeAll { $0 == button } }
            })) {
            // The same row for ticked and unticked buttons, and a fixed slot for the symbol: the
            // symbols differ in width, so the titles started at four different places.
            HStack(spacing: 8) {
                Image(systemName: button.symbol).frame(width: 22).accessibilityHidden(true)
                Text(button.title)
                Spacer()
                // Ticked buttons can be dragged into another order.
                Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                    .opacity(on ? 1 : 0)
                    .help(on ? String(localized: "Drag to move this button") : "")
                    .accessibilityHidden(true)
            }
            .frame(height: 22)
        }
    }
}

/// Settings > Tags: the tag list, its order, names and colours. Renaming, recolouring and deleting
/// also change every file that has the tag.
private struct TagSettings: View {
    @ObservedObject private var store = TagStore.shared
    @State private var newName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            List {
                ForEach(store.tags) { tag in
                    HStack(spacing: 10) {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                        Menu {
                            ForEach(TagStore.colorNames.indices, id: \.self) { i in
                                Button {
                                    store.setColor(i, for: tag.name)
                                } label: {
                                    if let color = TagStore.color(index: i) {
                                        Label { Text(TagStore.colorTitles[i]) } icon: { Image(nsImage: TagDot.image(color)) }
                                    } else {
                                        Text(TagStore.colorTitles[i])
                                    }
                                }
                            }
                        } label: {
                            Circle()
                                .fill(tag.color.map { Color(nsColor: $0) } ?? .clear)
                                .overlay(Circle().stroke(Color.secondary, lineWidth: tag.color == nil ? 1 : 0))
                                .frame(width: 12, height: 12)
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .fixedSize()
                        .help("Colour")
                        .accessibilityLabel(String(localized: "Colour of “\(tag.name)”"))
                        TagNameField(tag: tag)
                        Spacer()
                        Button {
                            store.delete(tag.name)
                        } label: {
                            Image(systemName: "minus.circle")
                                .accessibilityLabel(String(localized: "Delete “\(tag.name)”"))
                        }
                        .buttonStyle(.borderless)
                        .help("Delete the tag (also from the files that have it)")
                    }
                }
                .onMove { store.move(from: $0, to: $1) }
            }
            .listStyle(.bordered)
            .alternatingRowBackgrounds()
            .frame(height: SettingsList.height(rows: store.tags.count, rowHeight: 30))
            HStack {
                TextField("New tag", text: $newName).onSubmit(addTag)
                Button("Add", action: addTag).disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Text("Drag to reorder. Renaming, a new colour or deleting also changes every file that has the tag, so Finder shows the same.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
    }

    private func addTag() {
        if store.add(newName) { newName = "" }
    }
}

/// The height of a bordered list in Settings from its rows: a sensible least, and a most past which it scrolls.
enum SettingsList {
    static func height(rows: CGFloat, rowHeight: CGFloat) -> CGFloat {
        min(max(rows * rowHeight + 8, 120), 320)
    }
    static func height(rows: Int, rowHeight: CGFloat) -> CGFloat {
        height(rows: CGFloat(rows), rowHeight: rowHeight)
    }
}

/// A tag name that renames on Return or when the field loses focus.
private struct TagNameField: View {
    let tag: TagStore.Tag
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Name", text: $draft)
            .textFieldStyle(.plain)
            .focused($focused)
            .onAppear { draft = tag.name }
            .onChange(of: tag.name) { _, name in draft = name }
            .onSubmit(commit)
            .onChange(of: focused) { _, now in if !now { commit() } }
    }

    private func commit() {
        if draft.trimmingCharacters(in: .whitespaces).isEmpty { draft = tag.name; return }
        if draft != tag.name { TagStore.shared.rename(tag.name, to: draft) }
    }
}

/// Settings > General > Language. "System" follows the order in System Settings > General >
/// Language & Region; a choice here applies to Bamboo Files and Bamboo Phones only. macOS reads
/// it at launch (the app's AppleLanguages default), so it needs a restart.
struct LanguageSettings: View {
    /// Language codes with the language's own name, as macOS lists them.
    static let languages: [(code: String, name: String)] = [
        ("en", "English"), ("cs", "Čeština"), ("de", "Deutsch"), ("fr", "Français"),
        ("pl", "Polski"), ("es", "Español"), ("it", "Italiano"),
    ]
    private static let agentDomain = AppIdentity.sub("phones")

    @State private var choice = LanguageSettings.current
    private let atLaunch = LanguageSettings.current

    static var current: String {
        (UserDefaults.standard.persistentDomain(forName: AppIdentity.id)?["AppleLanguages"]
            as? [String])?.first ?? ""
    }

    var body: some View {
        Picker("Language", selection: $choice) {
            Text("System").tag("")
            Divider()
            ForEach(Self.languages, id: \.code) { Text(verbatim: $0.name).tag($0.code) }
        }
        .onChange(of: choice) { _, code in Self.set(code) }
        if choice != atLaunch {
            HStack {
                Text("Bamboo Files uses the new language after it restarts.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Restart Now") { Self.restart() }
            }
        }
    }

    private static func set(_ code: String) {
        for domain in [AppIdentity.id, agentDomain] {
            let value: CFPropertyList? = code.isEmpty ? nil : [code] as CFArray
            CFPreferencesSetAppValue("AppleLanguages" as CFString, value, domain as CFString)
            CFPreferencesAppSynchronize(domain as CFString)
        }
    }

    private static func restart() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "while kill -0 \(getpid()) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"",
                             Bundle.main.bundlePath]
        try? process.run()
        NSApp.terminate(nil)
    }
}
