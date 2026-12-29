import Foundation

/// Numbers from the decoder's reply. They come from inside a file anyone may have made, by way of a service
/// that such a file may have taken over, and `Int(…)` of one that does not fit ends the app (#141).
enum SafeNumber {
    /// Rounded; nil for what is not a number, is infinite, or is larger than anything a file can mean.
    static func whole(_ value: Double) -> Int? {
        guard value.isFinite, abs(value) < 1e15 else { return nil }
        return Int(value.rounded())
    }

    static func fourCharCode(_ value: Int?) -> FourCharCode? { value.flatMap { FourCharCode(exactly: $0) } }

    /// Seconds a picture of an animation stays: never none, never for ever.
    static func delay(_ seconds: Double) -> Double { seconds.isNaN ? 0.1 : min(max(seconds, 0.02), 60) }

    /// The stored width and height of a picture: zero is "not known".
    static func isPictureSize(_ width: Int, _ height: Int) -> Bool {
        (0...1_000_000).contains(width) && (0...1_000_000).contains(height)
    }
}
