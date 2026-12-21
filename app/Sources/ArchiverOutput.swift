import Foundation

/// The archive service names the folder it unpacked into. The app moves that folder, so it first
/// checks that the name is what the service makes: `…/bamboo-archiver/<session UUID>/out`.
enum ArchiverOutput {
    static let folderName = "bamboo-archiver"

    /// True when `url`, with every link in it resolved, is the "out" folder of a session folder.
    static func isServiceOutput(_ url: URL) -> Bool {
        let parts = url.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        let n = parts.count
        guard n >= 4 else { return false }
        return parts[n - 1] == "out" && UUID(uuidString: parts[n - 2]) != nil && parts[n - 3] == folderName
    }
}
