import SwiftUI

/// BAM-147: the content of a `.contextMenu` is evaluated when the view it is on is drawn, not when
/// the menu opens (measured: 84 builds for 42 drawn icons, none opened). Each build asks for the
/// applications that open the file and reads its tags, on the main thread. This view keeps the
/// way to build the items and calls it in its own `body`, which SwiftUI evaluates only for a menu
/// that is opening. `builds` counts those calls, for the test.
struct LazyMenu<Content: View>: View {
    static var builds: Int { BuildCounter.shared.value }
    let content: () -> Content
    init(@ViewBuilder _ content: @escaping () -> Content) { self.content = content }

    var body: some View {
        let _ = BuildCounter.shared.bump()
        content()
    }
}

final class BuildCounter: @unchecked Sendable {
    static let shared = BuildCounter()
    private let lock = NSLock()
    private var n = 0
    var value: Int { lock.withLock { n } }
    func bump() { lock.withLock { n += 1 } }
}
