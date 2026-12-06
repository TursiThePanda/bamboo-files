import CryptoKit
import SwiftUI

/// A file's checksum, to check a download against the one its website publishes.
enum Checksum {
    enum Algorithm: String, CaseIterable, Identifiable, Sendable {
        case sha256 = "SHA-256", sha512 = "SHA-512", sha1 = "SHA-1", md5 = "MD5"
        var id: String { rawValue }
    }

    /// Reads the file in 4 MB pieces off the main thread. `progress` gets 0...1 now and then.
    static func compute(_ url: URL, _ algorithm: Algorithm, progress: @escaping @Sendable (Double) -> Void) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            switch algorithm {
            case .sha256: return try run(SHA256.self, url, progress)
            case .sha512: return try run(SHA512.self, url, progress)
            case .sha1: return try run(Insecure.SHA1.self, url, progress)
            case .md5: return try run(Insecure.MD5.self, url, progress)
            }
        }.value
    }

    private static func run<H: HashFunction>(_: H.Type, _ url: URL, _ progress: @Sendable (Double) -> Void) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let total = Double((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        var hasher = H()
        var done = 0.0
        var lastReport = Date()
        while let data = try handle.read(upToCount: 4 << 20), !data.isEmpty {
            try Task.checkCancellation()
            hasher.update(data: data)
            done += Double(data.count)
            if total > 0, Date().timeIntervalSince(lastReport) > 0.1 {
                progress(done / total)
                lastReport = Date()
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// What a user pastes: a bare hash, "hash  file name" as shasum prints it, or with upper case.
    static func normalized(_ text: String) -> String {
        let first = text.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? ""
        return first.lowercased()
    }
}

/// The Checksum section of the inspector: pick an algorithm, calculate, copy, compare.
struct ChecksumView: View {
    let url: URL
    @AppStorage("checksumAlgorithm") private var algorithm: Checksum.Algorithm = .sha256
    @State private var result: String?
    @State private var progress: Double?
    @State private var compare = ""
    @State private var error: String?
    @State private var job: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("", selection: $algorithm) {
                    ForEach(Checksum.Algorithm.allCases) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
                .frame(maxWidth: 120)
                Spacer()
                if progress != nil {
                    Button("Stop") { stop() }
                } else {
                    Button(result == nil ? "Calculate" : "Calculate Again") { start() }
                }
            }
            if let progress {
                ProgressView(value: progress)
            }
            if let result {
                Text(result)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(result, forType: .string)
                    }
                    Spacer()
                }
                TextField("Paste a checksum to compare", text: $compare)
                    .font(.caption.monospaced())
                    .textFieldStyle(.roundedBorder)
                if !compare.trimmingCharacters(in: .whitespaces).isEmpty {
                    if Checksum.normalized(compare) == result {
                        Label("The checksums match", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Label("The checksums are different", systemImage: "xmark.circle.fill")
                            .foregroundStyle(.red)
                    }
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
        }
        .font(.callout)
        .padding(.vertical, 4)
        .onChange(of: algorithm) { stop(); result = nil }
        .task(id: url) { stop(); result = nil; compare = ""; error = nil }
        .onDisappear { stop() }
    }

    private func start() {
        stop()
        result = nil
        error = nil
        progress = 0
        let url = url, algorithm = algorithm
        job = Task {
            do {
                let hash = try await Checksum.compute(url, algorithm) { value in
                    Task { @MainActor in if progress != nil { progress = value } }
                }
                result = hash
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
            progress = nil
        }
    }

    private func stop() {
        job?.cancel()
        job = nil
        progress = nil
    }
}
