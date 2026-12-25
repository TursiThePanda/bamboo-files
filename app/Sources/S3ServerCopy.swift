import Foundation

// Copying one S3 object to another key on the server. A single CopyObject request is limited to
// 5 GB; bigger objects are copied in parts (CreateMultipartUpload, UploadPartCopy, Complete).
// The logic is here, apart from the HTTP, so it can be tested without a network.

/// The server calls a copy needs. S3Client implements it over HTTP; the tests use a fake.
protocol S3CopyTransport {
    /// `storageClass` is sent as x-amz-storage-class when not nil (CopyObject would otherwise reset it).
    func copyWhole(storageClass: String?) throws
    /// `headers` are the object's metadata and storage class for CreateMultipartUpload.
    func startUpload(headers: [String: String]) throws -> String
    func copyPart(uploadID: String, number: Int, range: ClosedRange<Int64>) throws -> String
    func complete(uploadID: String, etags: [String]) throws
    func abort(uploadID: String)
}

enum S3ServerCopy {
    /// What one CopyObject request can copy: 5 GiB.
    static let singleLimit: Int64 = 5 * 1_073_741_824
    /// Size of the parts of a big copy (a part may be 5 MiB to 5 GiB).
    static let partSize: Int64 = 1_073_741_824
    static let maxParts: Int64 = 10_000

    /// Byte ranges of the parts, all of `partSize` except a shorter last one. The part size grows
    /// when the object would need more than S3's 10 000 parts.
    static func ranges(size: Int64, partSize: Int64 = partSize) -> [ClosedRange<Int64>] {
        guard size > 0 else { return [] }
        let step = max(partSize, (size + maxParts - 1) / maxParts)
        var out: [ClosedRange<Int64>] = []
        var start: Int64 = 0
        while start < size {
            let end = min(start + step, size) - 1
            out.append(start...end)
            start = end + 1
        }
        return out
    }

    /// Headers of a HEAD answer that describe the object and must be given again when it is
    /// created: UploadPartCopy, unlike CopyObject, copies none of them.
    static let metadataHeaders = ["content-type", "content-disposition", "content-encoding",
                                  "content-language", "cache-control", "expires"]

    /// The storage class to ask for: the user's choice if any, else the source's. STANDARD is the
    /// default and is not sent (S3 HEAD leaves it out anyway).
    static func storageClass(source: String?, user: String) -> String? {
        let pick = user.isEmpty ? (source ?? "") : user
        return pick.isEmpty || pick == "STANDARD" ? nil : pick
    }

    /// CreateMultipartUpload headers from a HEAD answer's headers (names in any case).
    static func uploadHeaders(from head: [String: String], userStorageClass: String) -> [String: String] {
        var out: [String: String] = [:]
        var sourceClass: String?
        for (name, value) in head where !value.isEmpty {
            let key = name.lowercased()
            if metadataHeaders.contains(key) || key.hasPrefix("x-amz-meta-") { out[key] = value }
            if key == "x-amz-storage-class" { sourceClass = value }
        }
        if let cls = storageClass(source: sourceClass, user: userStorageClass) { out["x-amz-storage-class"] = cls }
        return out
    }

    /// `head` fetches the source's HEAD headers; it is only called for a copy in parts.
    static func copy(size: Int64, sourceStorageClass: String?, userStorageClass: String,
                     head: () throws -> [String: String], using transport: S3CopyTransport) throws {
        if size <= singleLimit {
            try transport.copyWhole(storageClass: storageClass(source: sourceStorageClass, user: userStorageClass))
            return
        }
        let uploadID = try transport.startUpload(headers: uploadHeaders(from: try head(), userStorageClass: userStorageClass))
        do {
            var etags: [String] = []
            for (i, range) in ranges(size: size).enumerated() {
                etags.append(try transport.copyPart(uploadID: uploadID, number: i + 1, range: range))
            }
            try transport.complete(uploadID: uploadID, etags: etags)
        } catch {
            transport.abort(uploadID: uploadID)
            throw error
        }
    }
}

/// The names S3 takes for a bucket.
enum S3BucketName {
    static func isValid(_ name: String) -> Bool {
        let letters = Set("abcdefghijklmnopqrstuvwxyz0123456789"), marks = Set("-.")
        guard (3...63).contains(name.count), let first = name.first, let last = name.last else { return false }
        return letters.contains(first) && letters.contains(last)
            && name.allSatisfy { letters.contains($0) || marks.contains($0) } && !name.contains("..")
    }
}
