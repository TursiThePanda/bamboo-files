import CryptoKit
import Foundation

/// The original of a turned picture, kept as what the turned file lacks (#124).
///
/// A turn writes a new orientation and leaves the rest of the file byte for byte as it was, so the
/// original can be put together from long runs of the turned file and a few bytes kept here (a few
/// hundred for a JPEG, a few hundred thousand for a PSD with much metadata). That does two things.
/// It shows, without decoding anything in the app, that the service's file still holds the picture:
/// when more than `mostKept` bytes would have to be kept, something else was lost or changed. And
/// Undo brings the original back exactly, without the service.
/// For a file under `mostKept` it shows nothing: anything would pass, and only Undo, which ends with the
/// app, brings such a picture back.
struct OriginalPicture: Sendable {
    enum Piece: Equatable, Sendable {
        /// These bytes of the turned file.
        case turned(Range<Int>)
        /// Bytes that are not in it.
        case kept(Data)
    }

    /// The most that may be missing from the turned file.
    static let mostKept = 1 << 20
    /// A file of many short pieces is not the same picture moved about, and looking for a piece in the
    /// whole file is slow: both have an end.
    private static let mostPieces = 10_000, mostSearches = 200

    let pieces: [Piece]
    private let turnedHash: SHA256.Digest
    private let originalHash: SHA256.Digest

    /// nil: the original cannot be made from `turned` and at most `mostKept` bytes more.
    init?(original: Data, turned: Data) {
        guard !original.isEmpty, !turned.isEmpty,
              let found = original.withUnsafeBytes({ a in turned.withUnsafeBytes { b in Self.compare(a, b) } }) else { return nil }
        pieces = found
        turnedHash = SHA256.hash(data: turned)
        originalHash = SHA256.hash(data: original)
    }

    var keptBytes: Int { pieces.reduce(0) { if case .kept(let data) = $1 { $0 + data.count } else { $0 } } }

    func isTurned(_ data: Data) -> Bool { SHA256.hash(data: data) == turnedHash }

    /// Writes the original. false: what came out is not the original (the turned file is another one).
    func write(from turned: Data, to output: FileHandle) throws -> Bool {
        var hash = SHA256()
        for piece in pieces {
            let part: Data
            switch piece {
            case .kept(let data): part = data
            case .turned(let range):
                guard range.upperBound <= turned.count else { return false }
                part = turned.subdata(in: turned.startIndex + range.lowerBound ..< turned.startIndex + range.upperBound)
            }
            hash.update(data: part)
            try output.write(contentsOf: part)
        }
        return hash.finalize() == originalHash
    }

    private static func compare(_ a: UnsafeRawBufferPointer, _ b: UnsafeRawBufferPointer) -> [Piece]? {
        let window = 32, near = 1 << 16
        var pieces: [Piece] = []
        var kept = 0, searches = 0
        var o = 0, n = 0   // where in the original and in the turned file

        func same(_ o: Int, _ n: Int) -> Int {
            let most = min(a.count - o, b.count - n)
            var l = 0
            while most - l >= 4096, memcmp(a.baseAddress! + o + l, b.baseAddress! + n + l, 4096) == 0 { l += 4096 }
            while l < most, a[o + l] == b[n + l] { l += 1 }
            return l
        }
        func look(_ at: Int, in range: Range<Int>) -> Int? {
            guard range.count >= window, let hit = memmem(b.baseAddress! + range.lowerBound, range.count, a.baseAddress! + at, window) else { return nil }
            return UnsafeRawPointer(hit) - b.baseAddress!
        }

        while o < a.count {
            let run = same(o, n)
            if run > 0 {
                pieces.append(.turned(n ..< n + run))
                o += run; n += run
                if o == a.count { break }
            }
            // The next place of the original that is in the turned file: near where it is expected
            // first, then anywhere (a TIFF's pixels move as a whole).
            var next: (o: Int, n: Int)?
            var at = o, step = 256
            while next == nil, at + window <= a.count, kept + at - o <= mostKept {
                // Not inside an even area: the same bytes are in many places there.
                var probe = at
                while probe + window < a.count, probe - at < near, a[probe] == a[probe + 1] { probe += 1 }
                if probe + window > a.count { probe = at }
                var hit = look(probe, in: max(0, n - near) ..< min(b.count, max(0, n + probe - o) + near))
                if hit == nil, searches < mostSearches { searches += 1; hit = look(probe, in: 0 ..< b.count) }
                if let hit {
                    var back = 0
                    while probe - back > o, hit - back > 0, a[probe - back - 1] == b[hit - back - 1] { back += 1 }
                    if back + same(probe, hit) >= 128 || probe + same(probe, hit) == a.count { next = (probe - back, hit - back) }
                }
                at += step
                step = min(step * 2, near)
            }
            let end = next?.o ?? a.count
            if end > o {
                kept += end - o
                guard kept <= mostKept else { return nil }
                pieces.append(.kept(Data(a[o ..< end])))
            }
            guard pieces.count <= mostPieces else { return nil }
            o = end
            n = next?.n ?? b.count
        }
        return pieces
    }
}

/// Puts a turned picture in the place of the original, and back. The file work of a turn, apart from
/// the decoder service, so that it can be tested with a service that lies.
enum PictureTurn {
    enum Failure: LocalizedError {
        case unsupported, damaged, wouldLose
        var errorDescription: String? {
            switch self {
            case .unsupported: String(localized: "This kind of picture cannot be rotated without re-saving it.")
            case .damaged: String(localized: "The picture was not rotated: the new file did not come out right.")
            case .wouldLose: String(localized: "The picture was not rotated: something else in the file would be lost or changed, for example a video stored with the photo.")
            }
        }
    }

    /// `write` makes the turned copy at the address it gets, `looksRight` looks at it. Nothing of what
    /// they say is enough to replace the original: the copy has to hold it (`OriginalPicture`).
    /// `isSame`: the file at `url` is still the one that was turned. Renamed, moved or trashed while the
    /// copy was being written, the swap would put the copy under the old name as a second file.
    static func turn(_ url: URL, isSame: () -> Bool, write: (URL) -> Bool, looksRight: (URL) -> Bool) throws -> OriginalPicture {
        try withCopy(of: url) { copy in
            guard write(copy) else { throw Failure.unsupported }
            let original = try Data(contentsOf: url, options: .mappedIfSafe)   // mapped only on a disk that cannot go away
            guard let size = (try FileManager.default.attributesOfItem(atPath: copy.path)[.size] as? NSNumber)?.intValue,
                  size > 0, size <= original.count + OriginalPicture.mostKept, looksRight(copy) else { throw Failure.damaged }
            guard let back = OriginalPicture(original: original, turned: try Data(contentsOf: copy, options: .mappedIfSafe)) else { throw Failure.wouldLose }
            try swap(copy, into: url, isSame: isSame)
            return back
        }
    }

    /// The original again, byte for byte. false: the file was changed since the turn, nothing was done.
    static func restore(_ url: URL, from original: OriginalPicture, isSame: () -> Bool) throws -> Bool {
        let turned = try Data(contentsOf: url, options: .mappedIfSafe)
        guard original.isTurned(turned) else { return false }
        return try withCopy(of: url) { copy in
            try Data().write(to: copy, options: .withoutOverwriting)
            let output = try FileHandle(forWritingTo: copy)
            defer { try? output.close() }
            guard try original.write(from: turned, to: output) else { return false }
            try output.synchronize()
            try swap(copy, into: url, isSame: isSame)
            return true
        }
    }

    private static func withCopy<T>(of url: URL, _ work: (URL) throws -> T) throws -> T {
        let folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        return try work(folder.appendingPathComponent(url.lastPathComponent))
    }

    private static func swap(_ copy: URL, into url: URL, isSame: () -> Bool) throws {
        // The copy gets the original's extended attributes (quarantine, where it came from, tags);
        // replaceItemAt keeps only some of them.
        copyAttributes(from: url, to: copy)
        guard isSame() else { throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: url.path]) }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: copy)
    }

    /// Copies every extended attribute the copy does not have yet.
    private static func copyAttributes(from source: URL, to target: URL) {
        let size = listxattr(source.path, nil, 0, XATTR_NOFOLLOW)
        guard size > 0 else { return }
        var names = [CChar](repeating: 0, count: size)
        guard listxattr(source.path, &names, size, XATTR_NOFOLLOW) == size else { return }
        for name in names.split(separator: 0).map({ String(decoding: $0.map { UInt8(bitPattern: $0) }, as: UTF8.self) }) {
            guard getxattr(target.path, name, nil, 0, 0, XATTR_NOFOLLOW) < 0 else { continue }
            let length = getxattr(source.path, name, nil, 0, 0, XATTR_NOFOLLOW)
            guard length >= 0 else { continue }
            var value = [UInt8](repeating: 0, count: length)
            guard getxattr(source.path, name, &value, length, 0, XATTR_NOFOLLOW) == length else { continue }
            setxattr(target.path, name, value, length, 0, XATTR_NOFOLLOW)
        }
    }
}
