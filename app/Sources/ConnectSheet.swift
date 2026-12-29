import AppKit
import SwiftUI

/// "Connect to Network Folder": SMB, NFS, WebDAV, SFTP, FTP and S3.
struct ConnectSheet: View {
    @ObservedObject var window: WindowModel
    var address: String?
    /// Where a successful connection is opened. Settings has no browser window of its own and passes the front one.
    var openURL: ((URL) -> Void)?
    @Environment(\.dismiss) private var dismiss

    @State private var server = Server(name: "", host: "", share: "")
    @State private var password = ""
    @State private var save = true
    /// New server: on. Editing: whether a password is really in the Keychain (set in prefill).
    @State private var rememberPassword = true
    @State private var busy = false
    @State private var isEdit = false
    @State private var showsMore = false
    @State private var attempt: Task<Void, Never>?
    @ObservedObject private var groups = ServerGroupStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            (isEdit ? Text("Edit Server") : Text("Connect to Server")).font(.title2.bold())

            // The label stays on one line beside the six segments (it used to wrap letter by letter).
            HStack(spacing: 10) {
                Text("Protocol").fixedSize()
                Picker("Protocol", selection: Binding(get: { server.proto }, set: { newValue in
                    // The plain-HTTP switch is not carried over silently from S3 to WebDAV or back.
                    if newValue != server.proto { server.plainHTTP = nil; server.webdavPlainHTTP = nil }
                    server.proto = newValue
                })) {
                    ForEach(NetProtocol.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            // The fields scroll when the window under the sheet is too short for all of them (the
            // sheet used to run over its lower edge, with the buttons out of reach).
            ScrollView {
            VStack(alignment: .leading, spacing: 14) {
            if server.proto == .sftp {
                Label("Uses the Mac's ssh: your keys, ~/.ssh/config aliases and known hosts work as in Terminal. Leave the folder empty for the home folder.",
                      systemImage: "terminal")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            if server.proto == .ftp {
                Label("FTP sends the password and files unencrypted unless the server offers TLS. Leave the user name empty for anonymous FTP.",
                      systemImage: "network")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            if server.proto == .s3 {
                Label("Amazon S3 or a compatible server (MinIO, RustFS, Garage, Ceph, Backblaze, Wasabi). Leave the bucket empty to see all buckets.",
                      systemImage: "cloud")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }

            Form {
                TextField(server.proto == .s3 ? String(localized: "Endpoint", comment: "S3 service address") : String(localized: "Server"),
                          text: $server.host, prompt: Text(hostPrompt))
                    // Pasted, not typed: a letter at a time the address would be split too early.
                    .onChange(of: server.host) { old, new in if new.count > old.count + 1 { fill(from: new) } }
                TextField(server.proto.shareLabel, text: $server.share, prompt: Text(sharePrompt))
                TextField(server.proto == .s3 ? String(localized: "Access key") : String(localized: "User name"), text: $server.user,
                          prompt: Text(server.proto == .nfs ? String(localized: "not used by NFS")
                                       : server.proto == .s3 ? "" : String(localized: "optional")))
                    .disabled(server.proto == .nfs)
                SecureField(server.proto == .s3 ? String(localized: "Secret key") : String(localized: "Password"), text: $password,
                            prompt: Text(isEdit ? String(localized: "leave empty to keep the saved one", comment: "Password field placeholder") : ""))
                    .disabled(server.proto == .nfs)
                if server.proto == .s3 {
                    TextField("Region", text: Binding(get: { server.region ?? "" }, set: { server.region = $0 }),
                              prompt: Text(verbatim: "us-east-1"))
                    Toggle("Plain HTTP, without TLS (test servers on the LAN only)",
                           isOn: Binding(get: { server.plainHTTP ?? false }, set: { server.plainHTTP = $0 }))
                    if server.plainHTTP ?? false {
                        Text("Files and requests travel unencrypted. Anyone on the network can read them and repeat a request for 15 minutes. The secret key itself is never sent.")
                            .font(.callout).foregroundStyle(.orange)
                    }
                }
                if server.proto == .webdav {
                    Toggle("Plain HTTP, without TLS (test servers on the LAN only)",
                           isOn: Binding(get: { server.webdavPlainHTTP ?? false }, set: { server.webdavPlainHTTP = $0 }))
                    if server.webdavPlainHTTP ?? false {
                        Text("Files and requests travel unencrypted, and so does the password if the server signs in with Basic. Anyone on the network can read them.",
                             comment: "Warning under the plain-HTTP switch for WebDAV")
                            .font(.callout).foregroundStyle(.orange)
                    }
                }
                if server.proto == .ftp {
                    Picker("Encryption", selection: Binding(get: { server.ftpSecurity ?? .plain }, set: { server.ftpSecurity = $0 })) {
                        ForEach(FTPSecurity.allCases) { Text($0.title).tag($0) }
                    }
                    if (server.ftpSecurity ?? .plain) != .plain {
                        Toggle("Accept a self-signed certificate (your own device on the LAN)",
                               isOn: Binding(get: { server.trustAnyCertificate ?? false }, set: {
                                   server.trustAnyCertificate = $0
                                   // Switching it off and on is how a changed certificate is accepted again.
                                   server.certificateSHA256 = nil
                               }))
                    }
                }
            }

            DisclosureGroup("More Options", isExpanded: $showsMore) {
                Form {
                    TextField("Name in sidebar", text: $server.name, prompt: Text(defaultName))
                    LabeledContent("Icon") { IconPicker(server: $server) }
                    if !groups.groups.isEmpty {
                        Picker("Group", selection: $server.groupID) {
                            Text("No Group").tag(UUID?.none)
                            ForEach(groups.groups) { Text($0.name).tag(UUID?.some($0.id)) }
                        }
                    }
                    if server.proto == .s3 {
                        Picker("Storage class", selection: $server.storageClass) {
                            Text("The server's default").tag(String?.none)
                            Text("Standard").tag(String?.some("STANDARD"))
                            Text("Standard, infrequent access").tag(String?.some("STANDARD_IA"))
                            Text("One zone, infrequent access").tag(String?.some("ONEZONE_IA"))
                            Text("Intelligent tiering").tag(String?.some("INTELLIGENT_TIERING"))
                            Text("Glacier instant retrieval").tag(String?.some("GLACIER_IR"))
                            Text("Reduced redundancy").tag(String?.some("REDUCED_REDUNDANCY"))
                        }
                    }
                }
                .padding(.top, 8)
            }

            VStack(alignment: .leading, spacing: 6) {
                Toggle("Save to Servers in the sidebar", isOn: $save).disabled(isEdit)
                Toggle(server.proto == .s3 ? String(localized: "Remember the secret key in the Keychain")
                                           : String(localized: "Remember the password in the Keychain"), isOn: $rememberPassword)
                    .disabled(!save || server.proto == .nfs)
                if server.proto.isMounted {
                    Toggle("Connect when Bamboo starts and reconnect after sleep or a network change", isOn: $server.autoMount)
                        .disabled(!save)
                }
            }

            Text(server.displayAddress).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            }
            // A scroll view cuts off what reaches over its edge, such as the outline of the active field.
            .padding(6)
            }
            .frame(maxHeight: bodyMaxHeight)
            .padding(-6)

            HStack {
                Spacer()
                Button("Cancel") { attempt?.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                if isEdit {
                    Button("Save") { if splitTyped() { store(); dismiss() } }
                }
                Button(isEdit ? String(localized: "Save and Connect") : String(localized: "Connect")) { connect() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(server.host.isEmpty || busy || (server.proto == .s3 && server.user.isEmpty))
                if busy { ProgressView().controlSize(.small) }
            }
        }
        .padding(20)
        .frame(width: 600)
        .onAppear(perform: prefill)
        // Escape, or the window closed.
        .onDisappear { if busy { attempt?.cancel() } }
    }

    /// What is left of the front window for the fields, below the title and protocol and above the buttons.
    private var bodyMaxHeight: CGFloat {
        let window = NSApp.keyWindow?.sheetParent ?? NSApp.keyWindow ?? NSApp.mainWindow
        return max(220, (window?.contentLayoutRect.height ?? 800) - 230)
    }

    private var hostPrompt: String {
        switch server.proto {
        case .s3: return String(localized: "s3.amazonaws.com or your endpoint")
        case .webdav: return "dav.example.com[:port]"
        case .sftp: return String(localized: "host[:port] or an alias from ~/.ssh/config")
        case .ftp: return "ftp.example.com[:port]"
        default: return String(localized: "nas.local or 192.168.1.10")
        }
    }

    private var sharePrompt: String {
        switch server.proto {
        case .smb: return "home"
        case .nfs: return "/volume1/share"
        case .webdav: return "remote.php/dav/files/user"
        case .sftp: return String(localized: "empty = home folder", comment: "Placeholder: leave the field empty for the home folder")
        case .ftp: return String(localized: "empty = the server's start folder", comment: "Placeholder: leave the field empty for the server's start folder")
        case .s3: return String(localized: "empty = all buckets", comment: "Placeholder: leave the field empty to list all buckets")
        }
    }

    private var defaultName: String {
        let share = server.share.split(separator: "/").last.map(String.init) ?? ""
        return share.isEmpty ? server.host : String(localized: "\(share) on \(server.host)", comment: "Default server name in the sidebar: share name, then host")
    }

    private func prefill() {
        if let existing = window.editingServer {
            server = existing
            isEdit = ServerStore.shared.servers.contains { $0.id == existing.id }
            showsMore = isEdit
            if isEdit { rememberPassword = Keychain.get(existing.id) != nil }
            return
        }
        if let address { fill(from: address) }
    }

    /// Puts the parts of a whole address into their fields. False when it is only a server name.
    @discardableResult
    private func fill(from address: String) -> Bool {
        guard let parts = NetProtocol.split(address, current: server.proto) else { return false }
        if parts.proto != server.proto || address.contains("://") {
            server.webdavPlainHTTP = parts.webdavPlainHTTP
            server.plainHTTP = parts.plainHTTP
        }
        server.proto = parts.proto
        if parts.ftpTLS { server.ftpSecurity = .explicit }
        server.host = parts.host
        if !parts.share.isEmpty { server.share = parts.share }
        if !parts.user.isEmpty { server.user = parts.user }
        if !parts.password.isEmpty { password = parts.password }
        return true
    }

    private func finalServer() -> Server {
        var s = server
        s.host = s.host.trimmingCharacters(in: .whitespaces)
        s.share = s.share.trimmingCharacters(in: .whitespaces)
        if s.name.trimmingCharacters(in: .whitespaces).isEmpty { s.name = defaultName }
        return s
    }

    private func store() {
        let s = finalServer()
        ServerStore.shared.add(s, password: rememberPassword && !password.isEmpty ? password : nil)
        if !rememberPassword { Keychain.delete(s.id) }
    }

    /// An address typed by hand is split when it is used.
    /// False when it cannot be read: a password in it must not end up in the name of a server.
    private func splitTyped() -> Bool {
        let typed = server.host
        guard typed.contains("://") || typed.contains("/") || typed.hasPrefix("\\\\") else { return true }
        if fill(from: typed) || !typed.contains("://") { return true }
        Alerts.error(String(localized: "The address cannot be read"),
                     detail: String(localized: "Enter the server, folder, user name and password in their own fields."))
        return false
    }

    private func connect() {
        guard splitTyped() else { return }
        let s = finalServer()
        // An edited server is stored first: that is what takes its old password away. A new one
        // only when it has connected, so that a typing error leaves no broken server behind (#22).
        if isEdit { store() }
        let keeps = save && !isEdit
        busy = true
        attempt = Task {
            let url = await ServerStore.shared.connect(s, password: password.isEmpty ? nil : password)
            guard !Task.isCancelled else {
                ServerStore.shared.abandon(s, mounted: url)
                return
            }
            busy = false
            if keeps, url != nil {
                ServerStore.shared.add(s, password: rememberPassword && !password.isEmpty ? password : nil, isConnected: true)
            }
            if !isEdit, url == nil { ServerStore.shared.abandon(s, mounted: nil) }
            if let url {
                (openURL ?? window.open)(url)
                dismiss()
            }
        }
    }
}
