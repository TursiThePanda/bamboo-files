import SwiftUI
import UniformTypeIdentifiers

/// Bamboo > Settings… (⌘,).
struct SettingsView: View {
    /// Settings opens on the pane last looked at (Apple's guidelines).
    @AppStorage("settingsPane") private var pane = "general"
    @State private var metrics: PaneMetrics?
    /// Content height per pane: measured off screen after Settings opens, then kept up to date from
    /// what the shown pane settles at. The window moves to it as soon as a pane is selected.
    @State private var heights: [String: CGFloat] = [:]

    static let width = SettingsWindowSizer.width
    private static let tags = ["general", "view", "sidebar", "tags", "servers", "archives", "phones"]

    var body: some View {
        TabView(selection: $pane) {
            tab("general", "General", "gearshape")
            tab("view", "View", "eye")
            tab("sidebar", "Sidebar", "sidebar.left")
            tab("tags", "Tags", "tag")
            tab("servers", "Servers", "server.rack")
            tab("archives", "Archives", "archivebox")
            tab("phones", "Phones", "smartphone")
        }
        // Panes that were renamed or merged: the last pane looked at may be an old name.
        .onAppear {
            pane = Self.current(pane)
            PaneHeights.measureAll(Self.tags, known: { Set(heights.keys) }, view: { content($0) },
                                   store: { heights[$0] = $1 })
        }
        // The window follows the selected pane like Finder's. SwiftUI did not resize it by itself,
        // so SettingsWindowSizer sets the size on the NSWindow.
        .frame(width: Self.width)
        .frame(minHeight: SettingsWindowSizer.minHeight, maxHeight: .infinity)
        .background(SettingsWindowSizer(pane: pane, metrics: metrics, heights: heights))
    }

    private func content(_ tag: String) -> AnyView {
        switch tag {
        case "view": return AnyView(ViewSettings())
        case "sidebar": return AnyView(SidebarSettings())
        case "tags": return AnyView(TagSettings())
        case "servers": return AnyView(ServersPane())
        case "archives": return AnyView(ArchiveSettings())
        case "phones": return AnyView(PhonesPane())
        default: return AnyView(GeneralSettings())
        }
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

    private func tab(_ tag: String, _ title: LocalizedStringKey, _ symbol: String) -> some View {
        SettingsPane(tag: tag, content: { content(tag) }) { settled in
            metrics = settled
            heights[settled.pane] = settled.content
        }
        .tabItem { Label(title, systemImage: symbol) }
        .tag(tag)
    }
}

private struct GeneralSettings: View {
    @ObservedObject private var settings = Settings.shared
    @State private var replacesFinder = DefaultFileViewer.isOn
    @ObservedObject private var tint = IconTint.shared
    /// Looked up once when Settings opens. As computed values they ran on every redraw (each
    /// step of the icon size sliders): LaunchServices queries and every terminal's Info.plist.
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

    private var ownAppTypes: String {
        settings.ownAppPictureTypes.map { UTType($0)?.localizedDescription ?? $0 }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .formatted(.list(type: .and))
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
                    Text("Default app of each file type").tag("system")
                    Divider()
                    ForEach(pictureApps, id: \.path) { app in
                        Label { Text(app.displayName) } icon: { Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)) }.tag(app.path)
                    }
                }
                if settings.imageApp != "system", !settings.ownAppPictureTypes.isEmpty {
                    HStack {
                        Text("Types with their own app, chosen in Get Info: \(ownAppTypes)")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("Reset") { settings.ownAppPictureTypes = [] }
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
                Picker("Path in the header", selection: $settings.pathLook) {
                    ForEach(PathLook.allCases) { Text($0.title).tag($0) }
                }
                Picker("View, sorting and groups", selection: $settings.viewPerFolder) {
                    Text("Same in all folders").tag(false)
                    Text("Separate for each folder").tag(true)
                }
                if settings.viewPerFolder {
                    Picker("New folders open in", selection: $settings.defaultViewMode) {
                        ForEach(ViewMode.allCases) { Text($0.title).tag($0) }
                    }
                } else {
                    Text("What you choose stays when you go to another folder. A new tab or window starts with your last choice.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                LabeledContent("Icon size in Details, Columns and List") {
                    Slider(value: $settings.listIconSize, in: Settings.listIconRange, step: 4)
                }
                LabeledContent("Icon size in Icons") {
                    Slider(value: $settings.gridIconSize, in: Settings.gridIconRange, step: 16)
                }
                Picker("Folder previews", selection: $settings.folderPreviews) {
                    ForEach(FolderPreviewStyle.allCases) { Text($0.title).tag($0) }
                }
                Text("In Icons, a folder shows some of the files in it. Folders on SFTP, FTP and S3 servers and phones, and those with an icon of their own, stay plain.")
                    .font(.callout).foregroundStyle(.secondary)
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

/// Settings > Servers > Server files.
private struct ServerTransferSettings: View {
    @ObservedObject private var settings = Settings.shared

    var body: some View {
        Form {
            Section("Server files") {
                Toggle("Upload a server file again each time it is saved", isOn: $settings.uploadEditedFiles)
                Text("A file opened from SFTP, FTP or S3 is edited in a local copy. When the app you edit it in saves it, Bamboo sends it back to the server. If the file changed on the server since you opened it, Bamboo asks first.")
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
        VStack(alignment: .leading, spacing: 6) {
            Text("More buttons in the header").font(.headline)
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
            // As tall as its rows, so that none is hidden; the whole pane scrolls when it is too long.
            .scrollDisabled(true)
            .frame(height: CGFloat(HeaderButton.allCases.count) * 30 + 8)
            Text("The header always has the arrows, the path with the search, +, View and Two Panes. Tick what you want between View and Two Panes, and drag the ticked buttons to change their order. They are shown with one pane, as long as they fit.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Restore Defaults") { settings.headerButtons = [] }
            }
        }
        // Little room above: the form over it already has its own.
        .padding(.horizontal, 20).padding(.bottom, 20).padding(.top, 4)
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
