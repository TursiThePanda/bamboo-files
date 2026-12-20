import Foundation

// The app's Keychain, Settings and ServerStore are big files of their own; S3.swift and FTP.swift
// use only these bits (TLS pinning is not exercised here).
enum Keychain {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var items: [UUID: String] = [:]
    static func get(_ id: UUID) -> String? { lock.withLock { items[id] } }
    static func set(_ password: String, for id: UUID) -> Bool { lock.withLock { items[id] = password; return true } }
    static func delete(_ id: UUID) { lock.withLock { items[id] = nil } }
}
enum Settings {
    nonisolated static var sharedS3PartMB: Int { 64 }
    nonisolated static var sharedS3StorageClass: String { "STANDARD" }
}
@MainActor final class ServerStore {
    static let shared = ServerStore()
    func pinCertificate(_ fingerprint: String, for id: UUID) {}
}
final class MTPSessions: Sendable {
    static let shared = MTPSessions()
    func client(for url: URL) throws -> RemoteClient { throw RemoteError.connection("no phones in tests") }
}
enum PhoneService { static var isInstalledCopy: Bool { false } }
