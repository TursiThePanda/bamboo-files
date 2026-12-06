import CryptoKit
import SwiftUI

/// A file's checksum, to check a download against the one its website publishes.
enum Checksum {
    enum Algorithm: String, CaseIterable, Identifiable, Sendable {
        case sha256 = "SHA-256", sha512 = "SHA-512", sha1 = "SHA-1", md5 = "MD5"
        var id: String { rawValue }
        /// Collisions can be made on purpose: a match shows the file was not damaged, not that
        /// nobody changed it.
        var isWeak: Bool { self == .sha1 || self == .md5 }
    }

    enum Failure: LocalizedError {
        case notAFile
        var errorDescription: String? { String(localized: "Only a regular file has a checksum.") }
    }

    /// Reads the file in 4 MB pieces off the main thread. `progress` gets 0...1 now and then.
    static func compute(_ url: URL, _ algorithm: Algorithm, progress: @escaping @Sendable (Double) -> Void) async throws -> String {
        // offMain passes Stop on to the reading loop; a plain detached task would not.
        try await offMain {
            switch algorithm {
            case .sha256: return try run(SHA256.self, url, progress)
            case .sha512: return try run(SHA512.self, url, progress)
            case .sha1: return try run(Insecure.SHA1.self, url, progress)
            case .md5: return try run(Insecure.MD5.self, url, progress)
            }
        }
    }

    private static func run<H: HashFunction>(_: H.Type, _ url: URL, _ progress: @Sendable (Double) -> Void) throws -> String {
        // A named pipe or a device would block the read for ever.
        var info = stat()
        guard stat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { throw Failure.notAFile }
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

    /// The hash in lines of equal length (32 characters or fewer), for showing only. Left to
    /// wrap, the text system broke it into uneven lines and put a hyphen at each break, which
    /// reads as part of the hash.
    static func lines(_ hash: String) -> String {
        let count = hash.count
        guard count > 32 else { return hash }
        let rows = (count + 31) / 32
        let width = (count + rows - 1) / rows
        var lines: [Substring] = []
        var rest = Substring(hash)
        while !rest.isEmpty {
            lines.append(rest.prefix(width))
            rest = rest.dropFirst(width)
        }
        return lines.joined(separator: "\n")
    }
}

/// The Checksum section of the inspector: pick an algorithm, calculate, copy, compare.
struct ChecksumView: View {
    let url: URL
    /// The file's date and size as the list has them: when they change, the hash on screen is
    /// for content that is no longer there.
    var modified: Date?
    var size: Int64?
    @AppStorage("checksumAlgorithm") private var algorithm: Checksum.Algorithm = .sha256
    @State private var result: Result?
    @State private var progress: Double?
    @State private var compare = ""
    @State private var error: String?
    @State private var job: Task<Void, Never>?
    @State private var jobID = UUID()

    /// The file in the state it was hashed in: a replaced or still growing file is another one.
    private struct Subject: Equatable { let url: URL; let modified: Date?; let size: Int64? }
    private var subject: Subject { Subject(url: url, modified: modified, size: size) }

    /// A hash with the file and algorithm it is for, so it never shows for another one.
    private struct Result: Equatable { let subject: Subject; let algorithm: Checksum.Algorithm; let hash: String }

    private var hash: String? {
        guard let result, result.subject == subject, result.algorithm == algorithm else { return nil }
        return result.hash
    }

    private var algorithmPicker: some View {
        Picker(String(localized: "Algorithm"), selection: $algorithm) {
            ForEach(Checksum.Algorithm.allCases) { Text($0.rawValue).tag($0) }
        }
        .labelsHidden()
        .frame(maxWidth: 120, alignment: .leading)
    }

    @ViewBuilder private var startButton: some View {
        if progress != nil {
            Button("Stop") { stop() }
        } else {
            Button(hash == nil ? "Calculate" : "Calculate Again") { start() }.fixedSize()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Side by side while both fit with a gap; a long "Calculate Again" (German, Spanish)
            // goes under the picker instead of pressing against it.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    algorithmPicker
                    Spacer(minLength: 0)
                    startButton
                }
                VStack(alignment: .leading, spacing: 8) {
                    algorithmPicker
                    startButton
                }
            }
            if let progress {
                ProgressView(value: progress)
            }
            if let hash {
                // Broken by Bamboo into even lines; in a narrower pane the text shrinks rather
                // than wraps. Copy below still gives the plain hash.
                let shown = Checksum.lines(hash)
                Text(shown)
                    .font(.caption.monospaced())
                    .lineLimit(shown.split(separator: "\n").count)
                    .minimumScaleFactor(0.5)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(Text(verbatim: hash))
                HStack {
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(hash, forType: .string)
                    }
                    Spacer()
                }
                TextField("Paste a checksum to compare", text: $compare)
                    .font(.caption.monospaced())
                    .textFieldStyle(.roundedBorder)
                if !compare.trimmingCharacters(in: .whitespaces).isEmpty {
                    if Checksum.normalized(compare) == hash {
                        if algorithm.isWeak {
                            // Not green: an MD5 or SHA-1 match can be forged.
                            Label("The checksums match", systemImage: "checkmark.circle")
                            Text("\(algorithm.rawValue) shows that the file is not damaged, but not that nobody changed it. Use SHA-256 when the website gives it.")
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            Label("The checksums match", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        }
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
        .onChange(of: hash) { _, new in
            if new != nil { AccessibilityNotification.Announcement(String(localized: "Checksum calculated")).post() }
        }
        .onChange(of: error) { _, text in if let text { AccessibilityNotification.Announcement(text).post() } }
        // Another file, or the same file changed: the old hash and its "match" go.
        .task(id: subject) { stop(); result = nil; compare = ""; error = nil }
        .onDisappear { stop() }
    }

    private func start() {
        stop()
        result = nil
        error = nil
        progress = 0
        let url = url, subject = subject, algorithm = algorithm, id = UUID()
        jobID = id
        job = Task {
            do {
                let hash = try await Checksum.compute(url, algorithm) { value in
                    Task { @MainActor in if jobID == id, progress != nil { progress = value } }
                }
                guard jobID == id, !Task.isCancelled else { return }
                result = Result(subject: subject, algorithm: algorithm, hash: hash)
            } catch is CancellationError {
            } catch {
                if jobID == id { self.error = error.localizedDescription }
            }
            if jobID == id { progress = nil; job = nil }
        }
    }

    private func stop() {
        job?.cancel()
        job = nil
        jobID = UUID()
        progress = nil
    }
}
