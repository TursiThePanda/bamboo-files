import Foundation

/// What a walk through local folders found so far. Used by Get Info and the inspector.
struct FolderSize: Equatable, Sendable {
    var bytes: Int64 = 0
    /// Space the files take on disk (blocks, compression, clones counted as macOS reports them).
    var allocated: Int64 = 0
    var files = 0
    var folders = 0
    var done = false

    /// Walks the folders off the main thread and reports about five times a second, then once
    /// more with `done` set. Ending the stream (the caller's task is cancelled) stops the walk.
    /// Symbolic links are not followed and other volumes mounted inside are left out.
    static func measure(_ roots: [URL]) -> AsyncStream<FolderSize> {
        AsyncStream { continuation in
            // On a Dispatch thread and through the volume's line: a walk of a share that does not answer
            // stays there, and each folder selected meanwhile would leave one more (#101).
            let task = Task { _ = try? await VolumeGate.shared.run(on: roots.first ?? URL(fileURLWithPath: "/", isDirectory: true), qos: .utility, stoppable: { cancelled in
                var size = FolderSize()
                var lastReport = Date()
                for root in roots {
                    let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: FolderWalk.keys)
                    while let url = walker?.nextObject() as? URL {
                        if cancelled() { continuation.finish(); return }
                        switch FolderWalk.kind(of: url) {
                        case .volume: walker?.skipDescendants()
                        case .directory: size.folders += 1
                        case .file(let bytes, let allocated, _):
                            size.bytes += bytes
                            size.allocated += allocated
                            size.files += 1
                        case .other: break
                        }
                        if Date().timeIntervalSince(lastReport) > 0.2 { continuation.yield(size); lastReport = Date() }
                    }
                }
                size.done = true
                continuation.yield(size)
                continuation.finish()
            })
                // Also when the walk never started (its caller gave up while it waited in line).
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
