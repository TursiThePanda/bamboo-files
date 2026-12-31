import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The app a file opens in, and the choice to open every file of its type with it: a section of
/// the inspector.
struct OpenWithControls: View {
    let url: URL
    @ObservedObject private var settings = Settings.shared
    @State private var apps: [URL] = []
    @State private var chosen: URL?
    @State private var note: String?
    /// Read in `load`, not while drawing: both ask the system (LaunchServices, the file's type).
    @State private var type: UTType?
    @State private var defaultApp: URL?

    /// A picture that a double-click opens somewhere else than in its default app, because of
    /// Settings > Picture viewer. The default app can then be chosen here too: without that, an app
    /// that already was the default could not be made to open the pictures.
    private var bypassesDefault: Bool {
        guard let picture = PictureOpener.pictureType(url) else { return false }
        return PictureOpener.of(picture, choice: settings.imageApp, ownApp: settings.ownAppPictureTypes) != .systemDefault
    }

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
            if let type, let chosen, chosen != defaultApp || bypassesDefault {
                Button("Use \(chosen.deletingPathExtension().lastPathComponent) for All \(type.localizedDescription ?? url.pathExtension) Files") {
                    Task {
                        do {
                            if chosen != defaultApp { try await NSWorkspace.shared.setDefaultApplication(at: chosen, toOpen: type) }
                            if let picture = PictureOpener.pictureType(url) { settings.ownAppPictureTypes.insert(picture.identifier) }
                            note = String(localized: "Done. Files of this type now open in \(chosen.deletingPathExtension().lastPathComponent).", comment: "%@ is an app name")
                            await load()
                        } catch {
                            note = error.localizedDescription
                        }
                    }
                }
            }
            if let chosen, chosen != defaultApp || bypassesDefault {
                Button("Open with \(chosen.deletingPathExtension().lastPathComponent)") {
                    NSWorkspace.shared.open([url], withApplicationAt: chosen, configuration: NSWorkspace.OpenConfiguration())
                }
            }
            if let note { Text(note).font(.callout).foregroundStyle(.secondary) }
        }
        // The inspector keeps this view while another file is selected.
        .task(id: url) { await load() }
    }

    /// Asked off the main thread: a slow or network volume must not freeze the window when the
    /// selection changes.
    private func load() async {
        let url = url
        let found = try? await VolumeGate.shared.run(on: url) { () -> (UTType?, URL?, [URL]) in
            let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
            let defaultApp = NSWorkspace.shared.urlForApplication(toOpen: url)
            var list = NSWorkspace.shared.urlsForApplications(toOpen: url)
            if let d = defaultApp { list.removeAll { $0 == d }; list.insert(d, at: 0) }
            // The same app can be installed twice (for example in /Applications and in a build folder).
            var seen = Set<String>()
            return (type, defaultApp, list.filter { seen.insert($0.lastPathComponent).inserted })
        }
        guard !Task.isCancelled, let found else { return }
        type = found.0
        defaultApp = found.1
        apps = found.2
        chosen = found.1 ?? found.2.first
    }
}

/// Holds a block observer's token so the block can remove itself.
final class ObserverToken: @unchecked Sendable {
    var value: NSObjectProtocol?
}
