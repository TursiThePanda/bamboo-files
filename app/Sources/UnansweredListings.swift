import Foundation

/// Counts the listings that are still waiting for the server, per connection. A search gives up on a
/// folder after 30 s but cannot interrupt the call, so its thread stays until the answer comes;
/// without a cap, searching again and again on a server that says nothing piles them up.
final class UnansweredListings: @unchecked Sendable {
    static let shared = UnansweredListings()
    static let limit = 4
    private let lock = NSLock()
    private var running: [ObjectIdentifier: Int] = [:]

    func run<T>(for owner: AnyObject, _ call: () throws -> T) throws -> T {
        let key = ObjectIdentifier(owner)
        let admitted: Bool = lock.withLock {
            if running[key, default: 0] >= Self.limit { return false }
            running[key, default: 0] += 1
            return true
        }
        guard admitted else {
            throw RemoteError.connection(String(localized: "The server has not answered several listings. Try the search again later."))
        }
        defer { lock.withLock { running[key, default: 1] -= 1 } }
        return try call()
    }
}
