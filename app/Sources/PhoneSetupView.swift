import AppKit
import Combine
import ServiceManagement
import SwiftUI

/// Explains why macFUSE is needed and walks through the two steps only the user can do.
struct PhoneSetupView: View {
    @ObservedObject private var service = PhoneService.shared
    let close: () -> Void
    private let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "smartphone").font(.system(size: 34)).foregroundStyle(.tint)
                Text("Open Android phones as a disk").font(.title2.bold())
            }
            Text("A Mac cannot open an Android phone’s files by itself. Android shares them over MTP, which macOS does not understand. Bamboo Files browses a plugged-in phone by itself, but then only Bamboo Files sees it. It also includes Droidmount, which turns the phone into a disk, so Finder and other apps see it too, like a USB stick.")
            Text("For that, macOS needs **macFUSE**, a free and widely used add-on that lets apps show other kinds of disks. Many apps use it for cloud and network drives. Its developer signs it and Apple checks it before it can be installed. Bamboo Files uses it through FSKit, Apple’s own interface for such add-ons, so no kernel extension and no change to your Mac’s security settings is needed.")
            Text("Installing it asks for your password once, as every installer does. It can be removed at any time with its own uninstaller. Without it, Bamboo Files still opens phones, only not as a disk.")
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 12) {
                step(1, "Install macFUSE", done: service.macFUSE == .ok) {
                    if let status = service.installStatus {
                        HStack(spacing: 6) { ProgressView().controlSize(.small); Text(status).font(.callout) }
                    } else {
                        Button("Install macFUSE…") { service.installMacFUSE() }
                    }
                }
                step(2, "Allow its file system extension", done: service.fileSystemExtension == .ok) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("In System Settings, switch the list to By Category, click ⓘ beside File System Extensions and turn on macFUSE and macFUSE (local).")
                            .font(.callout).foregroundStyle(.secondary)
                        Button("Open System Settings") { service.openExtensionSettings() }
                            .disabled(service.macFUSE != .ok)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))

            if service.isReady {
                Label("Ready. Plug in the phone, unlock it and choose File transfer in its USB notification.",
                      systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
            Spacer(minLength: 0)
            HStack {
                if !service.isReady {
                    Button("Not Now") {
                        service.setupDeclined = true
                        close()
                    }
                    .help("Bamboo Files will not ask again. Settings > General > Android phones has Set Up… whenever you want it.")
                }
                Spacer()
                Button(service.isReady ? "Done" : "Close") { close() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { service.refresh() }
        .onReceive(timer) { _ in service.refresh() }
    }

    @ViewBuilder
    private func step(_ number: Int, _ title: LocalizedStringKey, done: Bool, @ViewBuilder action: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: done ? "checkmark.circle.fill" : "\(number).circle")
                .foregroundStyle(done ? .green : .secondary)
                .font(.title3)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                if !done { action() }
            }
        }
    }
}

/// Settings > General > Android phones.
struct PhoneSettings: View {
    @ObservedObject private var service = PhoneService.shared

    var body: some View {
        if service.isAvailable {
            Section("Android phones") {
                Toggle("Open Android phones as a disk", isOn: $service.enabled)
                Toggle("Also when Bamboo Files is closed", isOn: $service.inBackground)
                    .disabled(!service.enabled)
                if service.enabled && service.inBackground && !PhoneService.isInstalledCopy {
                    Text("Move Bamboo Files to the Applications folder first. Phones open at login only for the copy there.")
                        .font(.callout).foregroundStyle(.orange)
                }
                LabeledContent("macFUSE") {
                    HStack(spacing: 8) {
                        Text(statusText).foregroundStyle(service.isReady ? .green : .orange)
                        Button("Set Up…") { service.showSetup() }
                    }
                }
                Text(footnote).font(.callout).foregroundStyle(.secondary)
            }
            .onAppear { service.refresh() }
        }
    }

    private var statusText: String {
        switch (service.macFUSE, service.fileSystemExtension) {
        case (.missing, _): return String(localized: "Not installed", comment: "macFUSE status in Settings.")
        case (.ok, .ok): return String(localized: "Ready", comment: "macFUSE status in Settings.")
        case (.ok, .missing): return String(localized: "Extension not allowed", comment: "macFUSE status in Settings.")
        default: return String(localized: "Checking…", comment: "macFUSE status in Settings.")
        }
    }

    private var footnote: String {
        if service.backgroundNeedsApproval {
            return String(localized: "macOS needs your approval for Bamboo Phones to run in the background: System Settings > General > Login Items & Extensions.")
        }
        if Phones.droidmountIsRunning {
            return String(localized: "Droidmount is running, so it opens the phones and Bamboo Files shows them.")
        }
        return String(localized: "A phone opens as a disk under This Mac, which Finder and other apps see too. Copies to it carry the file contents only. With the second switch, phones open even while Bamboo Files is closed, through a small background item called Bamboo Phones. Without macFUSE, or with the first switch off, Bamboo Files browses the phone by itself.")
    }
}
