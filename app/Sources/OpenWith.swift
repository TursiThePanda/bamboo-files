import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The app a file opens in, and the choice to open every file of its type with it: a section of
/// the inspector.
struct OpenWithControls: View {
    let url: URL
    @State private var apps: [URL] = []
    @State private var chosen: URL?
    @State private var note: String?
    /// Read in `load`, not while drawing: both ask the system (LaunchServices, the file's type).
    @State private var type: UTType?
    @State private var defaultApp: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("App", selection: $chosen) {
                ForEach(apps, id: \.self) { app in
                    Label {
                        let name = app.deletingPathExtension().lastPathComponent
                        Text(app == defaultApp ? String(localized: "\(name) (default)", comment: "%@ is the name of the app that opens this file by default") : name)
                    } icon: {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                    }
                    .tag(Optional(app))
                }
            }
            if let type, let chosen, chosen != defaultApp {
                Button("Use \(chosen.deletingPathExtension().lastPathComponent) for All \(type.localizedDescription ?? url.pathExtension) Files") {
                    Task {
                        do {
                            try await NSWorkspace.shared.setDefaultApplication(at: chosen, toOpen: type)
                            note = String(localized: "Done. Files of this type now open in \(chosen.deletingPathExtension().lastPathComponent).", comment: "%@ is an app name")
                            load()
                        } catch {
                            note = error.localizedDescription
                        }
                    }
                }
            }
            if let chosen, chosen != defaultApp {
                Button("Open with \(chosen.deletingPathExtension().lastPathComponent)") {
                    NSWorkspace.shared.open([url], withApplicationAt: chosen, configuration: NSWorkspace.OpenConfiguration())
                }
            }
            if let note { Text(note).font(.callout).foregroundStyle(.secondary) }
        }
        // The inspector keeps this view while another file is selected.
        .task(id: url) { load() }
    }

    private func load() {
        type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
        let defaultApp = NSWorkspace.shared.urlForApplication(toOpen: url)
        self.defaultApp = defaultApp
        var list = NSWorkspace.shared.urlsForApplications(toOpen: url)
        if let d = defaultApp { list.removeAll { $0 == d }; list.insert(d, at: 0) }
        // The same app can be installed twice (for example in /Applications and in a build folder).
        var seen = Set<String>()
        apps = list.filter { seen.insert($0.lastPathComponent).inserted }
        chosen = defaultApp ?? apps.first
    }
}

/// Holds a block observer's token so the block can remove itself.
final class ObserverToken: @unchecked Sendable {
    var value: NSObjectProtocol?
}
