import CryptoKit
import Foundation

// S3 and S3-compatible storage (AWS, Hetzner, Cloudflare R2, MinIO, RustFS...) through Bamboo's own
// small client: AWS Signature Version 4 over URLSession, path-style addresses
// (https://endpoint/bucket/key), which every S3 service accepts.
//
// Bamboo's address for it: s3://ACCESS_KEY@endpoint[:port]/bucket/folder/file. The secret key is in
// the Keychain under the saved server; region and http/https come from the saved server too.
//
// Like SFTPClient this is blocking on purpose: it runs on the copy queue's worker thread and in
// detached tasks, never on the main thread.

/// How to reach one S3 service; from the saved server.
struct S3Config: Sendable {
    var region: String
    var secure: Bool
    /// The class new objects get; empty: the server's default, and a copy keeps the class of its source.
    var storageClass = ""
    var serverID: UUID?
}

final class S3Sessions: @unchecked Sendable {
    static let shared = S3Sessions()
    private let lock = NSLock()
    private var configs: [String: S3Config] = [:]
    private var clients: [String: S3Client] = [:]

    /// `reset: false` keeps the live client: only the settings the connection does not depend on changed.
    func register(_ target: RemoteTarget, config: S3Config, reset: Bool = true) {
        lock.withLock {
            configs[target.key] = config
            if reset { clients[target.key] = nil }
        }
    }

    func client(for url: URL) throws -> S3Client {
        guard let target = RemoteTarget(url) else { throw RemoteError.connection(String(localized: "Not an s3:// address")) }
        return try lock.withLock {
            if let c = clients[target.key] { return c }
            guard let config = configs[target.key] else {
                throw RemoteError.connection(String(localized: "Save this S3 server first (Connect to Server): its secret key and region are kept with it."))
            }
            guard let access = target.user, !access.isEmpty,
                  let secret = config.serverID.flatMap(Keychain.get), !secret.isEmpty else {
                throw RemoteError.connection(String(localized: "The access key or secret key is missing. Edit the server and enter both."))
            }
            let c = S3Client(target: target, config: config, accessKey: access, secretKey: secret)
            clients[target.key] = c
            return c
        }
    }

    func disconnect(_ target: RemoteTarget) {
        lock.withLock { clients[target.key] = nil }
    }
}

enum S3Error: LocalizedError {
    case service(Int, String, String)
    case unsupported(String)

    var errorDescription: String? {
        switch self {
        case .service(let status, let code, let message):
            switch code {
            case "NoSuchBucket": return String(localized: "The bucket does not exist.")
            case "NoSuchKey": return String(localized: "The file does not exist.")
            case "AccessDenied": return String(localized: "Access denied. The key has no right to do this.")
            case "SignatureDoesNotMatch": return String(localized: "The secret key is wrong (the signature does not match).")
            case "InvalidAccessKeyId": return String(localized: "The access key is not known to the server.")
            case "BucketNotEmpty": return String(localized: "The bucket is not empty.")
            case "BucketAlreadyExists", "BucketAlreadyOwnedByYou": return String(localized: "A bucket with this name already exists.")
            case "InvalidBucketName": return String(localized: "Not a valid bucket name: use lowercase letters, digits, dots and dashes, 3 to 63 characters.")
            default: return message.isEmpty ? String(localized: "The server answered \(status) \(code)", comment: "HTTP status number, then the S3 error code") : "\(message) (\(code))"
            }
        case .unsupported(let what): return what
        }
    }
}

final class S3Client: @unchecked Sendable, RemoteClient {
    let target: RemoteTarget
    private let config: S3Config
    private let accessKey: String
    private let secretKey: String
    private let session: URLSession

    var hasPermissions: Bool { false }

    /// Files up to this size go in one request; bigger ones in parts of this size.
    let partSize = 64 * 1_048_576

    init(target: RemoteTarget, config: S3Config, accessKey: String, secretKey: String) {
        self.target = target
        self.config = config
        self.accessKey = accessKey
        self.secretKey = secretKey
        let conf = URLSessionConfiguration.ephemeral
        conf.timeoutIntervalForRequest = 60
        conf.httpMaximumConnectionsPerHost = 8
        // No cache: URLSession otherwise answers a later HEAD or DELETE of a downloaded file from
        // the cached GET, and the delete never reaches the server (seen with RustFS).
        conf.urlCache = nil
        conf.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: conf)
    }

    // MARK: Paths

    /// "/bucket/folder/file" -> ("bucket", "folder/file"); "/" -> (nil, "").
    private func split(_ path: String) -> (bucket: String?, key: String) {
        let parts = path.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: true).map(String.init)
        guard let bucket = parts.first else { return (nil, "") }
        return (bucket, parts.count > 1 ? parts[1] : "")
    }

    // MARK: RemoteClient

    func list(_ path: String) throws -> [RemoteEntry] {
        let (bucket, key) = split(path)
        guard let bucket else { return try listBuckets() }
        let prefix = key.isEmpty ? "" : (key.hasSuffix("/") ? key : key + "/")
        var entries: [RemoteEntry] = []
        var token: String?
        repeat {
            var query = [("list-type", "2"), ("delimiter", "/"), ("prefix", prefix), ("max-keys", "1000")]
            if let token { query.append(("continuation-token", token)) }
            let xml = try XMLTree(try send("GET", bucket: bucket, key: "", query: query).data)
            for p in xml.all("CommonPrefixes") {
                // Keys are anyone's text: "photos/../../.zshrc" is a valid key. Only names that stay
                // in this folder are listed.
                guard let full = p.child("Prefix")?.text, full.hasPrefix(prefix), full.count > prefix.count else { continue }
                let name = String(full.dropFirst(prefix.count).dropLast(full.hasSuffix("/") ? 1 : 0))
                if RemoteName.isSafe(name) { entries.append(Self.folder(name)) }
            }
            for c in xml.all("Contents") {
                guard let full = c.child("Key")?.text, full.hasPrefix(prefix), full != prefix, full.count > prefix.count else { continue }
                let name = String(full.dropFirst(prefix.count))
                guard RemoteName.isSafe(name) else { continue }
                let size = UInt64(c.child("Size")?.text ?? "") ?? 0
                let date = c.child("LastModified")?.text.flatMap(Self.parseDate)
                entries.append(Self.file(name, size: size, modified: date))
            }
            token = try Self.nextPage(xml, after: token)
        } while token != nil
        if entries.isEmpty && !prefix.isEmpty {
            // An empty listing of a folder that does not exist at all, as opposed to an empty one.
            guard try exists(prefix: prefix, bucket: bucket) else {
                throw S3Error.service(404, "NoSuchKey", "The folder does not exist.")
            }
        }
        return entries
    }

    /// The token of the page after this one, nil when this is the last. A list that is cut off and gives no
    /// way on is an error: taken for complete, a delete or a rename did a part of the folder and said it was
    /// done. An empty token, or the same one again, asked for the same page for ever (#149).
    private static func nextPage(_ xml: XMLTree, after token: String?) throws -> String? {
        guard xml.first("IsTruncated")?.text == "true" else { return nil }
        guard let next = xml.first("NextContinuationToken")?.text, !next.isEmpty, next != token else {
            throw S3Error.unsupported(String(localized: "The server sent only a part of the list of this folder."))
        }
        return next
    }

    /// One page of every key below a folder, no delimiter (for RemoteSearch.runFlat). Keys are given
    /// relative to the folder; keys outside it (a hostile endpoint) are left out.
    func listFlat(_ path: String, token: String?) throws -> RemoteSearch.FlatPage {
        let (bucket, key) = split(path)
        guard let bucket else { throw S3Error.unsupported(String(localized: "Search a bucket or a folder in it.")) }
        let prefix = key.isEmpty ? "" : (key.hasSuffix("/") ? key : key + "/")
        var query = [("list-type", "2"), ("prefix", prefix), ("max-keys", "1000")]
        if let token { query.append(("continuation-token", token)) }
        let xml = try XMLTree(try send("GET", bucket: bucket, key: "", query: query).data)
        var objects: [RemoteSearch.FlatObject] = []
        for c in xml.all("Contents") {
            guard let full = c.child("Key")?.text, full.hasPrefix(prefix), full.count > prefix.count else { continue }
            objects.append(RemoteSearch.FlatObject(
                key: String(full.dropFirst(prefix.count)), size: UInt64(c.child("Size")?.text ?? "") ?? 0,
                modified: c.child("LastModified")?.text.flatMap(Self.parseDate)))
        }
        let truncated = xml.first("IsTruncated")?.text == "true"
        let nextText = truncated ? xml.first("NextContinuationToken")?.text : nil
        let next = (nextText ?? "").isEmpty ? nil : nextText
        if token == nil, next == nil, !truncated, objects.isEmpty, !prefix.isEmpty, !(try exists(prefix: prefix, bucket: bucket)) {
            throw S3Error.service(404, "NoSuchKey", "The folder does not exist.")
        }
        return RemoteSearch.FlatPage(objects: objects, next: next, cut: truncated && next == nil)
    }

    private func listBuckets() throws -> [RemoteEntry] {
        let xml = try XMLTree(try send("GET", bucket: nil, key: "").data)
        return xml.all("Bucket").compactMap { b in
            // A hostile endpoint could list "..": names are filtered like object names.
            guard let name = b.child("Name")?.text, RemoteName.isSafe(name) else { return nil }
            var e = Self.folder(name)
            e.attributes.modifyTime = b.child("CreationDate")?.text.flatMap(Self.parseDate).flatMap(RemoteAttributes.time)
            return e
        }
    }

    func stat(_ path: String) throws -> RemoteAttributes {
        let (bucket, key) = split(path)
        guard let bucket else { return Self.folder("").attributes }
        if key.isEmpty {
            _ = try send("HEAD", bucket: bucket, key: "")
            return Self.folder(bucket).attributes
        }
        if !key.hasSuffix("/") {
            do {
                let r = try send("HEAD", bucket: bucket, key: key)
                let size = UInt64(r.response.value(forHTTPHeaderField: "Content-Length") ?? "") ?? 0
                let date = r.response.value(forHTTPHeaderField: "Last-Modified").flatMap(Self.parseHTTPDate)
                return Self.file(key, size: size, modified: date).attributes
            } catch S3Error.service(404, _, _) {}
        }
        let prefix = key.hasSuffix("/") ? key : key + "/"
        if try exists(prefix: prefix, bucket: bucket) { return Self.folder(key).attributes }
        throw S3Error.service(404, "NoSuchKey", "")
    }

    func isPresent(_ path: String) throws -> Bool {
        do { _ = try stat(path); return true } catch S3Error.service(404, _, _) { return false }
    }

    /// The object's headers; nil only when the server says that there is no such object. Any other
    /// error must not make a file look like a folder (#70).
    private func head(bucket: String, key: String) throws -> HTTPURLResponse? {
        do { return try send("HEAD", bucket: bucket, key: key).response } catch S3Error.service(404, _, _) { return nil }
    }

    private func exists(prefix: String, bucket: String) throws -> Bool {
        let query = [("list-type", "2"), ("prefix", prefix), ("max-keys", "1")]
        let xml = try XMLTree(try send("GET", bucket: bucket, key: "", query: query).data)
        return !xml.all("Contents").isEmpty || !xml.all("CommonPrefixes").isEmpty
    }

    /// At the top a new bucket; inside a bucket an empty "folder/" object, the way the AWS console does it.
    func makeDirectory(_ path: String) throws {
        let (bucket, key) = split(path)
        guard let bucket else { throw S3Error.unsupported(String(localized: "Choose a bucket first.")) }
        if key.isEmpty {
            var body = Data()
            if config.region != "us-east-1" {
                body = Data("<CreateBucketConfiguration xmlns=\"http://s3.amazonaws.com/doc/2006-03-01/\"><LocationConstraint>\(config.region)</LocationConstraint></CreateBucketConfiguration>".utf8)
            }
            _ = try send("PUT", bucket: bucket, key: "", body: body)
        } else {
            _ = try send("PUT", bucket: bucket, key: key.hasSuffix("/") ? key : key + "/", body: Data())
        }
    }

    func createEmptyFile(_ path: String) throws {
        let (bucket, key) = split(path)
        guard let bucket, !key.isEmpty else { throw S3Error.unsupported(String(localized: "Files go inside a bucket.")) }
        _ = try send("PUT", bucket: bucket, key: key, body: Data())
    }

    func removeRecursively(_ path: String) throws { try removeRecursively(path) { _ in } }

    /// One request for every thousand objects, so there is no need to give up.
    func removalSteps(_ path: String, check: () throws -> Void) throws -> Int? {
        try check()
        let (bucket, key) = split(path)
        guard let bucket else { return nil }
        do {
            if !key.isEmpty, !key.hasSuffix("/"), try head(bucket: bucket, key: key) != nil { return 1 }
            let prefix = key.isEmpty || key.hasSuffix("/") ? key : key + "/"
            return try allKeys(bucket: bucket, prefix: prefix).count + (key.isEmpty ? 1 : 0)
        } catch { return nil }
    }

    func removeRecursively(_ path: String, step: (String) throws -> Void) throws {
        let (bucket, key) = split(path)
        guard let bucket else { return }
        if !key.isEmpty && !key.hasSuffix("/") {
            if try head(bucket: bucket, key: key) != nil {
                try step((key as NSString).lastPathComponent)
                _ = try send("DELETE", bucket: bucket, key: key)
                return
            }
        }
        // A folder (or the whole bucket): every object under the prefix, then the bucket itself.
        let prefix = key.isEmpty ? "" : (key.hasSuffix("/") ? key : key + "/")
        for object in try allKeys(bucket: bucket, prefix: prefix) {
            try step((object as NSString).lastPathComponent)
            _ = try send("DELETE", bucket: bucket, key: object)
        }
        if key.isEmpty { try step(bucket); _ = try send("DELETE", bucket: bucket, key: "") }
    }

    func removeEmptyDirectory(_ path: String) throws {
        let (bucket, key) = split(path)
        guard let bucket, !key.isEmpty else { throw S3Error.unsupported(String(localized: "Files go inside a bucket.")) }
        let prefix = key.hasSuffix("/") ? key : key + "/"
        // A raw listing: every key counts, also those list() leaves out. Only the folder's own "dir/" marker may be there.
        let xml = try XMLTree(try send("GET", bucket: bucket, key: "", query: [("list-type", "2"), ("prefix", prefix), ("max-keys", "2")]).data)
        let keys = xml.all("Contents").compactMap { $0.child("Key")?.text }
        guard keys.allSatisfy({ $0 == prefix }) else { throw S3Error.unsupported(String(localized: "The folder is not empty.")) }
        if !keys.isEmpty { _ = try send("DELETE", bucket: bucket, key: prefix) }
    }

    private func allKeys(bucket: String, prefix: String) throws -> [String] {
        try allObjects(bucket: bucket, prefix: prefix).map(\.key)
    }

    /// `version`: tells one content of an object from another.
    private struct Object { let key: String, size: Int64, storageClass: String?, version: String }

    private func allObjects(bucket: String, prefix: String) throws -> [Object] {
        var objects: [Object] = []
        var token: String?
        repeat {
            var query = [("list-type", "2"), ("prefix", prefix), ("max-keys", "1000")]
            if let token { query.append(("continuation-token", token)) }
            let xml = try XMLTree(try send("GET", bucket: bucket, key: "", query: query).data)
            objects += xml.all("Contents").compactMap { c in
                c.child("Key")?.text.map { Object(key: $0, size: Int64(c.child("Size")?.text ?? "") ?? 0, storageClass: c.child("StorageClass")?.text,
                                                   version: (c.child("ETag")?.text ?? "") + " " + (c.child("LastModified")?.text ?? "")) }
            }
            token = try Self.nextPage(xml, after: token)
        } while token != nil
        return objects
    }

    /// All of the folder is under its new name, but some of the originals could not be deleted.
    struct OriginalsLeft: LocalizedError {
        let underlying: Error
        var errorDescription: String? { underlying.localizedDescription }
    }

    /// S3 cannot rename: copy on the server, then delete. A folder is every object under it.
    func rename(_ from: String, to: String) throws { try rename(from, to: to, cancelled: { false }) }

    /// Everything is copied before anything is deleted, so a folder is never divided between two places
    /// (#78). A copy that fails or is cancelled is taken away again and nothing has moved. `cancelled` is
    /// asked between two objects, and no more once the deleting has begun.
    func rename(_ from: String, to: String, cancelled: () -> Bool) throws {
        let (fb, fk) = split(from)
        let (tb, tk) = split(to)
        guard let fb, let tb, !fk.isEmpty, !tk.isEmpty else { throw S3Error.unsupported(String(localized: "A bucket cannot be renamed.")) }
        if !fk.hasSuffix("/"), let head = try head(bucket: fb, key: fk) {
            let size = Int64(head.value(forHTTPHeaderField: "Content-Length") ?? "") ?? 0
            try copyObject(fb, fk, tb, tk, size: size, sourceStorageClass: head.value(forHTTPHeaderField: "x-amz-storage-class"))
            _ = try send("DELETE", bucket: fb, key: fk)
            return
        }
        let fromPrefix = fk.hasSuffix("/") ? fk : fk + "/"
        let toPrefix = tk.hasSuffix("/") ? tk : tk + "/"
        var objects = try allObjects(bucket: fb, prefix: fromPrefix)
        // Nothing there: say so, or the caller takes it for a rename that worked.
        guard !objects.isEmpty else { throw S3Error.service(404, "NoSuchKey", "") }
        // On the way back of a move the place may hold the originals: then nothing is cleaned up there.
        let wasFree = try allObjects(bucket: tb, prefix: toPrefix).isEmpty
        var copied: [String: String] = [:]   // key -> the version that was copied
        do {
            // An object that somebody changes or adds meanwhile is copied once more, or the delete below
            // would take the newer content away.
            var rounds = 0
            while true {
                let open = objects.filter { copied[$0.key] != $0.version }
                if open.isEmpty { break }
                rounds += 1
                if rounds > 5 { throw S3Error.unsupported(String(localized: "The folder kept changing, so it was not moved.")) }
                for object in open {
                    if cancelled() { throw CancellationError() }
                    try copyObject(fb, object.key, tb, toPrefix + object.key.dropFirst(fromPrefix.count), size: object.size, sourceStorageClass: object.storageClass)
                    copied[object.key] = object.version
                }
                objects = try allObjects(bucket: fb, prefix: fromPrefix)
            }
        } catch {
            // The one that failed too: its answer may have been lost.
            if wasFree { for object in objects { _ = try? send("DELETE", bucket: tb, key: toPrefix + object.key.dropFirst(fromPrefix.count)) } }
            throw error
        }
        var failed: Error?
        for object in objects {
            do { _ = try send("DELETE", bucket: fb, key: object.key) } catch { failed = failed ?? error }
        }
        // One deleted by somebody else in between must not come back under the new name.
        let still = Set(objects.map(\.key))
        for key in copied.keys where !still.contains(key) { _ = try? send("DELETE", bucket: tb, key: toPrefix + key.dropFirst(fromPrefix.count)) }
        if let failed { throw OriginalsLeft(underlying: failed) }
    }

    /// One request up to 5 GB; bigger objects in parts (see S3ServerCopy).
    private func copyObject(_ fb: String, _ fk: String, _ tb: String, _ tk: String, size: Int64, sourceStorageClass: String?) throws {
        try S3ServerCopy.copy(size: size, sourceStorageClass: sourceStorageClass, userStorageClass: config.storageClass, head: {
            let fields = try self.send("HEAD", bucket: fb, key: fk).response.allHeaderFields
            var out: [String: String] = [:]
            for (k, v) in fields { if let k = k as? String, let v = v as? String { out[k] = v } }
            return out
        }, using: HTTPCopy(client: self, fb: fb, fk: fk, tb: tb, tk: tk))
    }

    private struct HTTPCopy: S3CopyTransport {
        let client: S3Client
        let fb: String, fk: String, tb: String, tk: String

        private var source: String { "/" + fb + "/" + S3Client.encode(fk, keepSlash: true) }

        func copyWhole(storageClass: String?) throws {
            var headers = ["x-amz-copy-source": source]
            if let storageClass { headers["x-amz-storage-class"] = storageClass }
            // S3 can answer 200 with an error inside the body.
            let r = try client.send("PUT", bucket: tb, key: tk, headers: headers)
            try S3Client.throwIfErrorBody(r.data)
        }

        func startUpload(headers: [String: String]) throws -> String {
            let start = try XMLTree(try client.send("POST", bucket: tb, key: tk, query: [("uploads", "")], headers: headers, body: Data()).data)
            guard let id = start.first("UploadId")?.text else { throw S3Error.unsupported(String(localized: "The server did not start the upload.")) }
            return id
        }

        func copyPart(uploadID: String, number: Int, range: ClosedRange<Int64>) throws -> String {
            let r = try client.send("PUT", bucket: tb, key: tk,
                                    query: [("partNumber", String(number)), ("uploadId", uploadID)],
                                    headers: ["x-amz-copy-source": source,
                                              "x-amz-copy-source-range": "bytes=\(range.lowerBound)-\(range.upperBound)"])
            let tree = try XMLTree(r.data)
            if let code = tree.first("Code")?.text { throw S3Error.service(200, code, tree.first("Message")?.text ?? "") }
            guard let etag = tree.first("ETag")?.text ?? r.response.value(forHTTPHeaderField: "ETag") else {
                throw S3Error.unsupported(String(localized: "A part was not accepted."))
            }
            return etag
        }

        func complete(uploadID: String, etags: [String]) throws {
            var xml = "<CompleteMultipartUpload>"
            for (i, etag) in etags.enumerated() {
                xml += "<Part><PartNumber>\(i + 1)</PartNumber><ETag>\(etag.replacingOccurrences(of: "&", with: "&amp;"))</ETag></Part>"
            }
            xml += "</CompleteMultipartUpload>"
            let r = try client.send("POST", bucket: tb, key: tk, query: [("uploadId", uploadID)], body: Data(xml.utf8))
            try S3Client.throwIfErrorBody(r.data)
        }

        func abort(uploadID: String) {
            _ = try? client.send("DELETE", bucket: tb, key: tk, query: [("uploadId", uploadID)])
        }
    }

    private static func throwIfErrorBody(_ data: Data) throws {
        let tree = try XMLTree(data)
        if let code = tree.first("Code")?.text {
            throw S3Error.service(200, code, tree.first("Message")?.text ?? "")
        }
    }

    func setPermissions(_ path: String, _ mode: UInt32) throws {
        throw S3Error.unsupported(String(localized: "S3 has no Unix permissions."))
    }

    func download(_ remote: String, to local: URL, progress: (Int64) -> Bool) throws {
        let (bucket, key) = split(remote)
        guard let bucket, !key.isEmpty else { throw S3Error.unsupported(String(localized: "Not a file.")) }
        let request = signed("GET", bucket: bucket, key: key, query: [], headers: [:], payloadHash: Self.emptyHash)
        let transfer = Transfer()
        try transfer.download(request, to: local, session: session, progress: progress)
    }

    func upload(_ local: URL, to remote: String, mode: UInt32, progress: (Int64) -> Bool) throws {
        let (bucket, key) = split(remote)
        guard let bucket, !key.isEmpty else { throw S3Error.unsupported(String(localized: "Files go inside a bucket.")) }
        let size = (try? local.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 } ?? 0
        if size <= partSize {
            var request = signed("PUT", bucket: bucket, key: key, query: [], headers: storageHeaders, payloadHash: "UNSIGNED-PAYLOAD")
            request.setValue(String(size), forHTTPHeaderField: "Content-Length")
            try Transfer().upload(request, file: local, session: session, progress: progress)
            return
        }
        try multipartUpload(local, size: size, bucket: bucket, key: key, progress: progress)
    }

    fileprivate var storageHeaders: [String: String] {
        let cls = config.storageClass
        return cls.isEmpty || cls == "STANDARD" ? [:] : ["x-amz-storage-class": cls]
    }

    /// Big files in parts: start, send each part (read from the file one part at a time), finish.
    /// Stopping or failing aborts the upload, so no half-made parts stay billed on the server.
    private func multipartUpload(_ local: URL, size: Int, bucket: String, key: String, progress: (Int64) -> Bool) throws {
        let start = try XMLTree(try send("POST", bucket: bucket, key: key, query: [("uploads", "")], headers: storageHeaders, body: Data()).data)
        guard let uploadID = start.first("UploadId")?.text else { throw S3Error.unsupported(String(localized: "The server did not start the upload.")) }
        let abort = { _ = try? self.send("DELETE", bucket: bucket, key: key, query: [("uploadId", uploadID)]) }
        do {
            let input = try FileHandle(forReadingFrom: local)
            defer { try? input.close() }
            var etags: [String] = []
            var done: Int64 = 0
            var number = 1
            while let chunk = try input.read(upToCount: partSize), !chunk.isEmpty {
                let base = done
                var request = signed("PUT", bucket: bucket, key: key,
                                     query: [("partNumber", String(number)), ("uploadId", uploadID)],
                                     headers: [:], payloadHash: "UNSIGNED-PAYLOAD")
                request.setValue(String(chunk.count), forHTTPHeaderField: "Content-Length")
                var stopped = false
                let response = try Transfer().upload(request, data: chunk, session: session) { sent in
                    if !progress(base + sent) { stopped = true; return false }
                    return true
                }
                if stopped { abort(); return }
                guard let etag = response?.value(forHTTPHeaderField: "ETag") else { throw S3Error.unsupported(String(localized: "A part was not accepted.")) }
                etags.append(etag)
                done += Int64(chunk.count)
                number += 1
            }
            var xml = "<CompleteMultipartUpload>"
            for (i, etag) in etags.enumerated() {
                xml += "<Part><PartNumber>\(i + 1)</PartNumber><ETag>\(etag.replacingOccurrences(of: "&", with: "&amp;"))</ETag></Part>"
            }
            xml += "</CompleteMultipartUpload>"
            let finish = try send("POST", bucket: bucket, key: key, query: [("uploadId", uploadID)], body: Data(xml.utf8))
            // S3 can answer 200 with an error inside the body.
            let tree = try XMLTree(finish.data)
            if let code = tree.first("Code")?.text {
                throw S3Error.service(200, code, tree.first("Message")?.text ?? "")
            }
            _ = progress(Int64(size))
        } catch {
            abort()
            throw error
        }
    }

    // MARK: Requests

    @discardableResult
    private func send(_ method: String, bucket: String?, key: String, query: [(String, String)] = [],
                      headers: [String: String] = [:], body: Data? = nil) throws -> (data: Data, response: HTTPURLResponse) {
        let payload = body ?? Data()
        var request = signed(method, bucket: bucket, key: key, query: query, headers: headers,
                             payloadHash: Self.sha256Hex(payload))
        if method == "PUT" || method == "POST" { request.httpBody = payload }
        let (data, response) = try Transfer.perform(request, session: session)
        guard (200..<300).contains(response.statusCode) else {
            let tree = try? XMLTree(data)
            throw S3Error.service(response.statusCode,
                                  tree?.first("Code")?.text ?? (response.statusCode == 404 ? "NoSuchKey" : "HTTP\(response.statusCode)"),
                                  tree?.first("Message")?.text ?? "")
        }
        return (data, response)
    }

    /// A request signed with AWS Signature Version 4.
    private func signed(_ method: String, bucket: String?, key: String, query: [(String, String)],
                        headers extra: [String: String], payloadHash: String) -> URLRequest {
        let now = Date()
        let amzDate = Self.amzFormatter.string(from: now)
        let day = String(amzDate.prefix(8))
        var path = "/"
        if let bucket { path += Self.encode(bucket, keepSlash: false) + "/" + Self.encode(key, keepSlash: true) }
        if bucket != nil && key.isEmpty { path = "/" + Self.encode(bucket!, keepSlash: false) }
        let encodedQuery: [(name: String, value: String)] = query.map { pair in
            (name: Self.encode(pair.0, keepSlash: false), value: Self.encode(pair.1, keepSlash: false))
        }
        let sortedQuery = encodedQuery.sorted { a, b in a.name == b.name ? a.value < b.value : a.name < b.name }
        let canonicalQuery = sortedQuery.map { $0.name + "=" + $0.value }.joined(separator: "&")
        let hostHeader = target.host + (target.port.map { ":\($0)" } ?? "")
        var headers = extra.reduce(into: [String: String]()) { $0[$1.key.lowercased()] = $1.value }
        headers["host"] = hostHeader
        headers["x-amz-date"] = amzDate
        headers["x-amz-content-sha256"] = payloadHash
        let names = headers.keys.sorted()
        let canonicalHeaders = names.map { "\($0):\(headers[$0]!.trimmingCharacters(in: .whitespaces))\n" }.joined()
        let signedHeaders = names.joined(separator: ";")
        let canonicalRequest = [method, path, canonicalQuery, canonicalHeaders, signedHeaders, payloadHash].joined(separator: "\n")
        let scope = "\(day)/\(config.region)/s3/aws4_request"
        let stringToSign = ["AWS4-HMAC-SHA256", amzDate, scope, Self.sha256Hex(Data(canonicalRequest.utf8))].joined(separator: "\n")
        var signingKey = SymmetricKey(data: Data("AWS4\(secretKey)".utf8))
        for part in [day, config.region, "s3", "aws4_request"] {
            signingKey = SymmetricKey(data: Data(HMAC<SHA256>.authenticationCode(for: Data(part.utf8), using: signingKey)))
        }
        let signature = HMAC<SHA256>.authenticationCode(for: Data(stringToSign.utf8), using: signingKey)
            .map { String(format: "%02x", $0) }.joined()

        let scheme = config.secure ? "https" : "http"
        var request = URLRequest(url: URL(string: "\(scheme)://\(hostHeader)\(path)\(canonicalQuery.isEmpty ? "" : "?" + canonicalQuery)")!)
        request.httpMethod = method
        for (name, value) in headers where name != "host" { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue("AWS4-HMAC-SHA256 Credential=\(accessKey)/\(scope), SignedHeaders=\(signedHeaders), Signature=\(signature)",
                         forHTTPHeaderField: "Authorization")
        return request
    }

    // MARK: Helpers

    static let emptyHash = sha256Hex(Data())

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// AWS URI encoding: everything but A-Z a-z 0-9 - . _ ~ (and "/" in keys) as %XX.
    static func encode(_ text: String, keepSlash: Bool) -> String {
        var allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        if keepSlash { allowed.insert("/") }
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    private static let amzFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return f
    }()

    /// Made once, not per listed object; parsing with them is thread-safe.
    nonisolated(unsafe) private static let isoFractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) private static let iso = ISO8601DateFormatter()
    private static let httpDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f
    }()

    static func parseDate(_ text: String) -> Date? {
        isoFractional.date(from: text) ?? iso.date(from: text)
    }

    static func parseHTTPDate(_ text: String) -> Date? {
        httpDate.date(from: text)
    }

    static func folder(_ name: String) -> RemoteEntry {
        RemoteEntry(name: name, longName: "", attributes: RemoteAttributes(permissions: 0o040755))
    }

    static func file(_ name: String, size: UInt64, modified: Date?) -> RemoteEntry {
        RemoteEntry(name: name, longName: "", attributes: RemoteAttributes(
            size: size, permissions: 0o100644, modifyTime: modified.flatMap(RemoteAttributes.time)))
    }
}

/// One HTTP exchange, waited for on the calling (background) thread, with progress for transfers.
private final class Transfer: NSObject, URLSessionDataDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    private let done = DispatchSemaphore(value: 0)
    private var output: FileHandle?
    private var received: Int64 = 0
    private var sent: Int64 = 0
    private var failure: Error?
    /// Writing the download to disk failed (a full disk): the task is cancelled and this is reported.
    private var writeError: Error?
    private var response: HTTPURLResponse?
    private var errorBody = Data()
    private let lock = NSLock()

    static func perform(_ request: URLRequest, session: URLSession) throws -> (Data, HTTPURLResponse) {
        let wait = DispatchSemaphore(value: 0)
        // Set by the completion handler before it signals; read after the wait.
        nonisolated(unsafe) var result: (Data?, URLResponse?, Error?)
        let task = session.dataTask(with: request) { d, r, e in result = (d, r, e); wait.signal() }
        task.resume()
        wait.wait()
        if let e = result.2 { throw e }
        guard let http = result.1 as? HTTPURLResponse else { throw S3Error.unsupported(String(localized: "No answer from the server.")) }
        return (result.0 ?? Data(), http)
    }

    func download(_ request: URLRequest, to local: URL, session: URLSession, progress: (Int64) -> Bool) throws {
        FileManager.default.createFile(atPath: local.path, contents: nil)
        output = try FileHandle(forWritingTo: local)
        defer { try? output?.close() }
        let delegateSession = URLSession(configuration: session.configuration, delegate: self, delegateQueue: nil)
        defer { delegateSession.finishTasksAndInvalidate() }
        let task = delegateSession.dataTask(with: request)
        task.resume()
        try watch(task) { progress(lock.withLock { received }) }
        try check()
        if lock.withLock({ failure == nil }) { try output?.finishWriting() }
    }

    func upload(_ request: URLRequest, file: URL, session: URLSession, progress: (Int64) -> Bool) throws {
        let delegateSession = URLSession(configuration: session.configuration, delegate: self, delegateQueue: nil)
        defer { delegateSession.finishTasksAndInvalidate() }
        let task = delegateSession.uploadTask(with: request, fromFile: file)
        task.resume()
        try watch(task) { progress(lock.withLock { sent }) }
        try check()
    }

    /// Returns the answer, or nil when `progress` stopped the upload.
    func upload(_ request: URLRequest, data: Data, session: URLSession, progress: (Int64) -> Bool) throws -> HTTPURLResponse? {
        let delegateSession = URLSession(configuration: session.configuration, delegate: self, delegateQueue: nil)
        defer { delegateSession.finishTasksAndInvalidate() }
        let task = delegateSession.uploadTask(with: request, from: data)
        task.resume()
        try watch(task) { progress(lock.withLock { sent }) }
        try check()
        return lock.withLock { failure == nil ? response : nil }
    }

    /// Reports progress until the task ends; cancels it when `progress` says stop.
    private func watch(_ task: URLSessionTask, progress: () -> Bool) throws {
        while done.wait(timeout: .now() + 0.1) == .timedOut {
            if !progress() { task.cancel(); done.wait(); return }
        }
        _ = progress()
    }

    private func check() throws {
        if let writeError = lock.withLock({ writeError }) { throw writeError }
        if let failure, (failure as? URLError)?.code != .cancelled { throw failure }
        guard let response else { return }
        guard (200..<300).contains(response.statusCode) else {
            let tree = try? XMLTree(errorBody)
            throw S3Error.service(response.statusCode, tree?.first("Code")?.text ?? "HTTP\(response.statusCode)",
                                  tree?.first("Message")?.text ?? "")
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        lock.withLock { self.response = response as? HTTPURLResponse }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let ok = lock.withLock { (response?.statusCode ?? 200) < 300 }
        if ok, let output {
            do {
                try output.write(contentsOf: data)
            } catch {
                lock.withLock { if writeError == nil { writeError = error } }
                dataTask.cancel()
                return
            }
            lock.withLock { received += Int64(data.count) }
        } else {
            errorBody.append(data)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        lock.withLock { sent = totalBytesSent }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.withLock {
            failure = error
            if response == nil { response = task.response as? HTTPURLResponse }
        }
        done.signal()
    }
}

/// A small XML reader for S3's answers: elements with text and children, found by name.
final class XMLTree: NSObject, XMLParserDelegate {
    final class Node {
        let name: String
        var text: String?
        var children: [Node] = []
        init(_ name: String) { self.name = name }
        func child(_ name: String) -> Node? { children.first { $0.name == name } }
    }

    private let root = Node("")
    private var stack: [Node] = []
    private var buffer = ""

    init(_ data: Data) throws {
        super.init()
        stack = [root]
        guard !data.isEmpty else { return }
        let parser = XMLParser(data: data)
        parser.delegate = self
        if !parser.parse() { throw parser.parserError ?? S3Error.unsupported(String(localized: "The server's answer could not be read.")) }
    }

    func all(_ name: String) -> [Node] {
        var out: [Node] = []
        func walk(_ n: Node) { for c in n.children { if c.name == name { out.append(c) }; walk(c) } }
        walk(root)
        return out
    }

    func first(_ name: String) -> Node? { all(name).first }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        let node = Node(name)
        stack.last?.children.append(node)
        stack.append(node)
        buffer = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { buffer += string }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if let node = stack.popLast(), node.children.isEmpty { node.text = buffer }
        buffer = ""
    }
}
