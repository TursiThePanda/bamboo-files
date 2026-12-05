import Combine
import AppKit
import SwiftUI

/// Archive formats Bamboo writes. ZIP goes through ditto both ways so macOS metadata survives;
/// tar formats through the system bsdtar; 7z, RAR and anything encrypted through the bundled 7-Zip.
enum ArchiveFormat: String, CaseIterable, Identifiable {
    case zip, sevenZip, tarGz, tarXz, tarBz2, tar
    var id: String { rawValue }

    var title: String {
        switch self {
        case .zip: return "ZIP"
        case .sevenZip: return "7z"
        case .tarGz: return "tar.gz"
        case .tarXz: return "tar.xz"
        case .tarBz2: return "tar.bz2"
        case .tar: return "tar"
        }
    }

    var fileExtension: String {
        switch self {
        case .zip: return "zip"
        case .sevenZip: return "7z"
        case .tarGz: return "tar.gz"
        case .tarXz: return "tar.xz"
        case .tarBz2: return "tar.bz2"
        case .tar: return "tar"
        }
    }

    /// bsdtar options for writing this format (not used for ZIP).
    var tarOptions: [String] {
        switch self {
        case .zip, .sevenZip: return []
        case .tarGz: return ["-z"]
        case .tarXz: return ["-J"]
        case .tarBz2: return ["-j"]
        case .tar: return []
        }
    }

    /// Extensions Bamboo can extract (the last one, or the last two for .tar.gz and the like).
    static let readable: Set<String> = [
        "zip", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz", "7z", "rar", "xar", "cpio",
        "lzma", "jar", "001",
    ]

    /// All parts of a split archive (name.7z.001, .002…), or just the archive.
    static func parts(of url: URL) -> [URL] {
        guard url.pathExtension == "001" else { return [url] }
        let stem = url.deletingPathExtension().path
        return (1...999).map { URL(fileURLWithPath: stem + String(format: ".%03d", $0)) }
            .prefix { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Formats that can carry a password.
    var canEncrypt: Bool { self == .zip || self == .sevenZip }

    static func isArchive(_ url: URL) -> Bool { url.isFileURL && readable.contains(url.pathExtension.lowercased()) }

    /// "photos.tar.gz" -> "photos"
    static func baseName(_ url: URL) -> String {
        var name = url.deletingPathExtension().lastPathComponent
        // "photos.7z.001" -> "photos.7z" -> "photos"
        if url.pathExtension == "001" { name = (name as NSString).deletingPathExtension }
        if (name as NSString).pathExtension.lowercased() == "tar" { name = (name as NSString).deletingPathExtension }
        return name
    }
}

/// The bundled 7-Zip console program (app/Tools/7zz, copied next to the Bamboo executable).
enum SevenZip {
    static var path: String? { Bundle.main.url(forAuxiliaryExecutable: "7zz")?.path }

    /// Extensions 7-Zip extracts better than bsdtar (bsdtar cannot decrypt 7z and reads RAR 5 only in part).
    static let preferred: Set<String> = ["7z", "rar", "001"]

    /// True when the archive needs a password: its names are encrypted (7z with -mhe) or a file in it is.
    /// Called off the main thread.
    static func isEncrypted(_ archive: URL) -> Bool {
        guard let path else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        // No -p: 7-Zip reads a password from stdin when it needs one; an empty stdin makes it give up.
        // ("-p" with nothing after it means an empty password when reading, but "ask" when writing.)
        process.arguments = ["l", "-slt", "--", archive.path]
        process.standardInput = FileHandle.nullDevice
        let out = Pipe()
        process.standardOutput = out
        process.standardError = out
        guard (try? process.run()) != nil else { return false }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        return ["Encrypted = +", "Cannot open encrypted archive", "Break signaled", "Wrong password"].contains { text.contains($0) }
    }
}

/// Passwords of archives, kept in the Keychain when Settings > Archives asks for it. When an
/// encrypted archive is extracted, the saved ones are tried before the person is asked.
enum ArchivePasswords {
    private static let service = "cz.red-panda.bamboo.archive"
    private static let account = "passwords"

    static func all() -> [String] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }

    static func remember(_ password: String) {
        var list = all().filter { $0 != password }
        list.insert(password, at: 0)
        save(Array(list.prefix(50)))
    }

    static func forgetAll() { save([]) }

    private static func save(_ list: [String]) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        guard !list.isEmpty, let data = try? JSONEncoder().encode(list) else {
            SecItemDelete(base as CFDictionary)
            return
        }
        // Updated in place: deleting first lost every saved password when the add then failed.
        let status = KeychainItem.store(data, service: service, account: account, label: "Bamboo Files archive passwords")
        if status != errSecSuccess {
            // Called from the copy queue's worker thread too.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    Alerts.error(String(localized: "The archive password could not be saved"),
                                 detail: String(localized: "The Keychain refused it. It may be locked, or access was denied."))
                }
            }
        }
    }
}

/// Password dialogs for archives.
@MainActor
enum ArchivePasswordPrompt {
    /// Asks for the password of an archive being extracted. nil: cancelled.
    static func forExtracting(_ archive: URL, wrong: Bool) -> String? {
        let alert = NSAlert()
        let name = archive.lastPathComponent
        alert.messageText = wrong
            ? String(localized: "Wrong password for “\(name)”. Try again.", comment: "%@ is an archive name")
            : String(localized: "“\(name)” is encrypted", comment: "%@ is an archive name")
        alert.informativeText = String(localized: "Enter the password to extract it.")
        alert.addButton(withTitle: String(localized: "Extract", comment: "Button that extracts an archive"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        alert.accessoryView = field
        // Lay the alert out first: before that the accessory view is not in the window yet and the
        // field does not get the cursor.
        alert.layout()
        alert.window.initialFirstResponder = field
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty else { return nil }
        return field.stringValue
    }
}

/// How a compressed archive is split into parts.
enum ArchiveSplit: Equatable {
    case none
    /// Parts of this many bytes (the last one smaller).
    case size(Int64)
    /// This many parts of the same size.
    case parts(Int)
}

/// File > Compress…: format, password and splitting in one dialog.
@MainActor
enum CompressDialog {
    struct Options {
        var format: ArchiveFormat
        var password: String?
        var split: ArchiveSplit
    }

    final class Model: ObservableObject {
        @Published var format: ArchiveFormat
        @Published var password = ""
        @Published var repeated = ""
        @Published var splitMode = 0          // 0 none, 1 by size, 2 by count
        @Published var sizeMB = 100.0
        @Published var parts = 2
        @Published var problem: String?
        init(format: ArchiveFormat) { self.format = format }
    }

    static func run(count: Int) -> Options? {
        let model = Model(format: ArchiveFormat(rawValue: Settings.shared.archiveFormat) ?? .zip)
        model.sizeMB = Settings.shared.archiveSplitMB
        let alert = NSAlert()
        alert.messageText = String(localized: "Compress \(count) items", comment: "Title of the Compress… dialog")
        alert.addButton(withTitle: String(localized: "Compress", comment: "Button in the Compress… dialog"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        let host = NSHostingView(rootView: CompressOptionsView(model: model))
        // As tall as the form, no more: a fixed height left empty bands above and below it.
        // Rows come and go (part size, the hint line), so it is fitted again after each change.
        func fit() {
            host.frame.size = NSSize(width: 320, height: 1)
            host.frame.size = NSSize(width: 320, height: ceil(host.fittingSize.height))
        }
        fit()
        alert.accessoryView = host
        let watch = model.objectWillChange.sink { _ in
            DispatchQueue.main.async {
                let before = host.frame.height
                fit()
                if host.frame.height != before { alert.layout() }
            }
        }
        defer { watch.cancel() }
        // SwiftUI's text fields keep Escape for themselves, so the Cancel button never saw it.
        let escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 53, event.window === alert.window else { return event }
            alert.buttons[1].performClick(nil)
            return nil
        }
        defer { if let escape { NSEvent.removeMonitor(escape) } }
        while true {
            guard alert.runModal() == .alertFirstButtonReturn else { return nil }
            let canEncrypt = model.format.canEncrypt
            if canEncrypt && model.password != model.repeated {
                model.problem = String(localized: "The two passwords are not the same.")
                continue
            }
            var split = ArchiveSplit.none
            if canEncrypt && model.splitMode == 1 {
                guard model.sizeMB >= 1 else { model.problem = String(localized: "A part must be at least 1 MB."); continue }
                split = .size(Int64(model.sizeMB * 1_000_000))
                Settings.shared.archiveSplitMB = model.sizeMB
            } else if canEncrypt && model.splitMode == 2 {
                guard (2...999).contains(model.parts) else { model.problem = String(localized: "Choose 2 to 999 parts."); continue }
                split = .parts(model.parts)
            }
            let password = canEncrypt && !model.password.isEmpty ? model.password : nil
            if let password, Settings.shared.rememberArchivePasswords { ArchivePasswords.remember(password) }
            return Options(format: model.format, password: password, split: split)
        }
    }
}

private struct CompressOptionsView: View {
    @ObservedObject var model: CompressDialog.Model

    var body: some View {
        Form {
            Picker("Format", selection: $model.format) {
                ForEach(ArchiveFormat.allCases) { Text($0.title).tag($0) }
            }
            SecureField("Password", text: $model.password, prompt: Text("None"))
                .disabled(!model.format.canEncrypt)
            SecureField("Repeat", text: $model.repeated)
                .disabled(!model.format.canEncrypt || model.password.isEmpty)
            Picker("Split", selection: $model.splitMode) {
                Text("Don't split").tag(0)
                Text("Into parts of a size").tag(1)
                Text("Into a number of parts").tag(2)
            }
            .disabled(!model.format.canEncrypt)
            if model.splitMode == 1 {
                TextField("Part size (MB)", value: $model.sizeMB, format: .number)
            } else if model.splitMode == 2 {
                Stepper("\(model.parts) parts", value: $model.parts, in: 2...999)
            }
            if let problem = model.problem {
                Text(problem).foregroundStyle(.red)
            } else if !model.format.canEncrypt {
                Text("A password and splitting need ZIP or 7z.").foregroundStyle(.secondary)
            } else if !model.password.isEmpty {
                (model.format == .sevenZip && Settings.shared.encryptArchiveNames
                     ? Text("AES-256. The file names are hidden too.") : Text("AES-256. The file names stay readable."))
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .padding(.top, 4)
    }
}
