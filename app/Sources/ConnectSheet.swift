import SwiftUI

/// "Connect to Network Folder": SMB, NFS, WebDAV, SFTP, FTP and S3.
struct ConnectSheet: View {
    @ObservedObject var window: WindowModel
    var address: String?
    @Environment(\.dismiss) private var dismiss

    @State private var server = Server(name: "", host: "", share: "")
    @State private var password = ""
    @State private var save = true
    @State private var rememberPassword = true
    @State private var busy = false
    @State private var isEdit = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(isEdit ? "Edit Server" : "Connect to Server").font(.title2.bold())

            // The label stays on one line beside the six segments (it used to wrap letter by letter).
            HStack(spacing: 10) {
                Text("Protocol").fixedSize()
                Picker("Protocol", selection: $server.proto) {
                    ForEach(NetProtocol.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            if server.proto == .sftp {
                Label("Uses the Mac's ssh: your keys, ~/.ssh/config aliases and known hosts work as in Terminal. Leave the folder empty for the home folder.",
                      systemImage: "terminal")
                    .font(.callout).foregroundStyle(.secondary)
            }

            if server.proto == .ftp {
                Label("FTP sends the password and files unencrypted unless the server offers TLS. Leave the user name empty for anonymous FTP.",
                      systemImage: "network")
                    .font(.callout).foregroundStyle(.secondary)
            }

            if server.proto == .s3 {
                Label("Amazon S3 or a compatible server (MinIO, RustFS, Garage, Ceph, Backblaze, Wasabi). Leave the bucket empty to see all buckets.",
                      systemImage: "cloud")
                    .font(.callout).foregroundStyle(.secondary)
            }

            Form {
                TextField(server.proto == .s3 ? "Endpoint" : "Server", text: $server.host, prompt: Text(hostPrompt))
                TextField(server.proto.shareLabel, text: $server.share, prompt: Text(sharePrompt))
                TextField(server.proto == .s3 ? "Access key" : "User name", text: $server.user,
                          prompt: Text(server.proto == .nfs ? "not used by NFS" : server.proto == .s3 ? "" : "optional"))
                    .disabled(server.proto == .nfs)
                SecureField(server.proto == .s3 ? "Secret key" : "Password", text: $password,
                            prompt: Text(isEdit ? "leave empty to keep the saved one" : ""))
                    .disabled(server.proto == .nfs)
                if server.proto == .s3 {
                    TextField("Region", text: Binding(get: { server.region ?? "" }, set: { server.region = $0 }),
                              prompt: Text("us-east-1"))
                    Toggle("Plain HTTP, without TLS (test servers on the LAN only)",
                           isOn: Binding(get: { server.plainHTTP ?? false }, set: { server.plainHTTP = $0 }))
                }
                if server.proto == .ftp {
                    Picker("Encryption", selection: Binding(get: { server.ftpSecurity ?? .plain }, set: { server.ftpSecurity = $0 })) {
                        ForEach(FTPSecurity.allCases) { Text($0.title).tag($0) }
                    }
                    if (server.ftpSecurity ?? .plain) != .plain {
                        Toggle("Accept a self-signed certificate (your own device on the LAN)",
                               isOn: Binding(get: { server.trustAnyCertificate ?? false }, set: { server.trustAnyCertificate = $0 }))
                    }
                }
                TextField("Name in sidebar", text: $server.name, prompt: Text(defaultName))
            }

            VStack(alignment: .leading, spacing: 6) {
                Toggle("Save to Servers in the sidebar", isOn: $save).disabled(isEdit)
                Toggle(server.proto == .s3 ? "Remember the secret key in the Keychain" : "Remember the password in the Keychain", isOn: $rememberPassword)
                    .disabled(!save || server.proto == .nfs)
                if server.proto.isMounted {
                    Toggle("Connect when Bamboo starts and reconnect after sleep or a network change", isOn: $server.autoMount)
                        .disabled(!save)
                }
            }

            Text(server.displayAddress).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                if isEdit {
                    Button("Save") { store(); dismiss() }
                }
                Button(isEdit ? "Save and Connect" : "Connect") { connect() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(server.host.isEmpty || busy || (server.proto == .s3 && server.user.isEmpty))
                if busy { ProgressView().controlSize(.small) }
            }
        }
        .padding(20)
        .frame(width: 600)
        .onAppear(perform: prefill)
    }

    private var hostPrompt: String {
        switch server.proto {
        case .s3: return "s3.amazonaws.com or your endpoint"
        case .webdav: return "dav.example.com[:port]"
        case .sftp: return "host[:port] or an alias from ~/.ssh/config"
        case .ftp: return "ftp.example.com[:port]"
        default: return "nas.local or 192.168.1.10"
        }
    }

    private var sharePrompt: String {
        switch server.proto {
        case .smb: return "home"
        case .nfs: return "/volume1/share"
        case .webdav: return "remote.php/dav/files/user"
        case .sftp: return "empty = home folder"
        case .ftp: return "empty = the server's start folder"
        case .s3: return "empty = all buckets"
        }
    }

    private var defaultName: String {
        let share = server.share.split(separator: "/").last.map(String.init) ?? ""
        return share.isEmpty ? server.host : "\(share) on \(server.host)"
    }

    private func prefill() {
        if let existing = window.editingServer {
            server = existing
            isEdit = ServerStore.shared.servers.contains { $0.id == existing.id }
            return
        }
        guard let address, let url = URL(string: address), let scheme = url.scheme?.lowercased() else { return }
        switch scheme {
        case "nfs": server.proto = .nfs
        case "https", "http", "webdav", "davs": server.proto = .webdav
        case "sftp": server.proto = .sftp
        case "s3": server.proto = .s3
        case "ftp": server.proto = .ftp
        case "ftps": server.proto = .ftp; server.ftpSecurity = .explicit
        default: server.proto = .smb
        }
        server.host = url.port.map { "\(url.host ?? ""):\($0)" } ?? (url.host ?? "")
        server.share = String(url.path.drop(while: { $0 == "/" }))
        server.user = url.user ?? ""
        password = url.password ?? ""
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

    private func connect() {
        let s = finalServer()
        if save || isEdit { store() }
        busy = true
        Task {
            let url = await ServerStore.shared.connect(s, password: password.isEmpty ? nil : password)
            busy = false
            if let url {
                window.open(url)
                dismiss()
            }
        }
    }
}
