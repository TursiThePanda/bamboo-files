import Foundation

/// BAM-134: what a phone thumbnail's decode result means for the row: count it, delete the cached
/// file, or try again later. No UI, so it is tested alone (scripts/test.sh).
struct ThumbVerdict {
    enum Kind { case image, notAPicture, noAnswer, unavailable }
    enum Action { case use, nothing, deleteFile }

    private var undecodable: [String: Int] = [:]
    private var noAnswer: [String: Int] = [:]

    /// True when the phone is not asked for this picture again.
    func giveUp(_ key: String) -> Bool {
        undecodable[key, default: 0] >= 2 || noAnswer[key, default: 0] >= 3
    }

    mutating func decide(_ key: String, _ kind: Kind, fileExists: Bool) -> Action {
        switch kind {
        case .image:
            return .use
        case .unavailable:
            // The service is not up: nothing is known about the picture, nothing is counted.
            return .nothing
        case .noAnswer:
            // Timeout, crash, cold start: a few tries, the file stays. A poison file that crashes
            // the service lands here every time, so it stops after 3.
            noAnswer[key, default: 0] += 1
            return .nothing
        case .notAPicture:
            // The file went (cache cleared, trimmed, fetched twice): not the picture's fault.
            guard fileExists else { return .nothing }
            // Forget the file; one more try, then the phone is not asked again.
            undecodable[key, default: 0] += 1
            return .deleteFile
        }
    }
}
