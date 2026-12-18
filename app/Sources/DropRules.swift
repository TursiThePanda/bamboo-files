import AppKit
import Combine
import Quartz
import SwiftUI

extension FileQueue {
    /// Drop target helper: Finder's rule of move on the same disk, copy otherwise.
    func copyOrMove(_ urls: [URL], to folder: URL) {
        let sources = urls.filter { $0.deletingLastPathComponent().standardizedFileURL != folder.standardizedFileURL }
        guard !sources.isEmpty else { return }
        let op = DropRules.operation(sources: sources, folder: folder, mask: [.copy, .move])
        if op == .move { move(sources, to: folder) } else { copy(sources, to: folder) }
    }
}

/// Finder's rules: same disk moves, another disk copies; ⌥ forces copy, ⌘ forces move.
@MainActor
enum DropRules {
    static func urls(_ info: NSDraggingInfo) -> [URL] {
        let pb = info.draggingPasteboard
        // Server files dragged inside Bamboo carry their address in Bamboo's own type.
        let remote = (pb.pasteboardItems ?? []).compactMap { $0.string(forType: RemoteDragItem.addressType) }.compactMap(URL.init(string:))
        if !remote.isEmpty { return remote }
        return Clipboard.fileURLs(on: pb)
    }

    /// The top level of a phone lists its storages, not files: nothing can be put there, only
    /// into a storage or a folder below it.
    static func isPhoneRoot(_ folder: URL) -> Bool {
        folder.isMTP && (folder.path.isEmpty || folder.path == "/")
    }

    static func operation(_ info: NSDraggingInfo, into folder: URL) -> NSDragOperation {
        if isPhoneRoot(folder) { return [] }
        let sources = urls(info)
        guard !sources.isEmpty else { return promises(info).isEmpty || !folder.isFileURL ? [] : .copy }
        if sources.allSatisfy({ $0.deletingLastPathComponent().normalized == folder.normalized }) { return [] }
        if sources.contains(where: { $0.normalized == folder.normalized }) { return [] }
        return operation(sources: sources, folder: folder, mask: info.draggingSourceOperationMask,
                         drag: info.draggingSequenceNumber)
    }

    /// Whether the last drag asked about stays on one disk, per target folder. A drop is
    /// validated on every mouse move, and asking every dragged file for its disk each time
    /// stuttered with thousands of files and could hang over a share.
    private static var sameVolumeAnswer: (drag: Int, folder: URL, same: Bool)?

    /// `drag`: the drag's sequence number, when the question comes from a drag in progress.
    static func operation(sources: [URL], folder: URL, mask: NSDragOperation, drag: Int? = nil) -> NSDragOperation {
        let flags = NSEvent.modifierFlags
        if flags.contains(.option) { return .copy }
        if flags.contains(.command) { return .move }
        // Same disk (or same server) moves; anything else copies.
        let sameVolume: Bool
        if let drag, let known = sameVolumeAnswer, known.drag == drag, known.folder == folder {
            sameVolume = known.same
        } else {
            let target = folder.isFileURL ? folder.volumeURL : nil
            sameVolume = sources.allSatisfy { src in
                if src.isFileURL && folder.isFileURL { return src.volumeURL == target }
                return !src.isFileURL && !folder.isFileURL && RemoteTarget(src)?.key == RemoteTarget(folder)?.key
            }
            if let drag { sameVolumeAnswer = (drag, folder, sameVolume) }
        }
        if sameVolume && mask.contains(.move) { return .move }
        return .copy
    }

    static func perform(_ info: NSDraggingInfo, into folder: URL) -> Bool {
        if isPhoneRoot(folder) { return false }
        let sources = urls(info)
        guard !sources.isEmpty else { return receivePromises(info, into: folder) }
        let op = operation(sources: sources, folder: folder, mask: info.draggingSourceOperationMask,
                           drag: info.draggingSequenceNumber)
        if op == .move { FileQueue.shared.move(sources, to: folder) } else { FileQueue.shared.copy(sources, to: folder) }
        return true
    }

    // MARK: File promises

    /// Files that exist only once dropped (Mail attachments, Photos, Safari images): the other
    /// app writes them into the folder itself, as it does for Finder.
    private static func promises(_ info: NSDraggingInfo) -> [NSFilePromiseReceiver] {
        info.draggingPasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? []
    }

    private static let promiseQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        return queue
    }()

    private static func receivePromises(_ info: NSDraggingInfo, into folder: URL) -> Bool {
        let receivers = promises(info)
        guard folder.isFileURL, !receivers.isEmpty else { return false }
        for receiver in receivers {
            receiver.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: promiseQueue) { @Sendable url, error in
                let name = url.lastPathComponent
                let message = error?.localizedDescription
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        if let message {
                            Alerts.error(String(localized: "“\(name)” could not be saved here", comment: "%@ is a file name"), detail: message)
                        }
                        // Folders on a phone or share do not report the new file themselves.
                        RemoteFiles.changed(folder)
                    }
                }
            }
        }
        return true
    }
}
