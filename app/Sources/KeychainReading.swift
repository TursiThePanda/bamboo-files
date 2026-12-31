import Foundation
import Security

/// What reading a Keychain item came to. "There is none" and "the Keychain said no" are two things: after a
/// refused read nobody knows what is saved, and writing would replace it (#126).
enum KeychainReading {
    case found(Data)
    case none
    case refused(OSStatus)

    init(status: OSStatus, data: Data?) {
        switch status {
        case errSecSuccess: self = data.map { .found($0) } ?? .refused(status)
        case errSecItemNotFound: self = .none
        default: self = .refused(status)
        }
    }

    var data: Data? { if case .found(let data) = self { data } else { nil } }

    /// The saved list of passwords with `password` in front, at most `limit` of them. Nil when it is not known
    /// what is saved: then nothing may be written. Data that is no such list is of no use to anyone and is replaced.
    func passwords(adding password: String, limit: Int = 50) -> [String]? {
        if case .refused = self { return nil }
        return Array(([password] + passwords.filter { $0 != password }).prefix(limit))
    }

    var passwords: [String] { data.flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? [] }
}
