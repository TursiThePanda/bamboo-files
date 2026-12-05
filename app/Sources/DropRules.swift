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

    static func operation(_ info: NSDraggingInfo, into folder: URL) -> NSDragOperation {
        let sources = urls(info)
        guard !sources.isEmpty else { return [] }
        if sources.allSatisfy({ $0.deletingLastPathComponent().normalized == folder.normalized }) { return [] }
        if sources.contains(where: { $0.normalized == folder.normalized }) { return [] }
        return operation(sources: sources, folder: folder, mask: info.draggingSourceOperationMask)
    }

    static func operation(sources: [URL], folder: URL, mask: NSDragOperation) -> NSDragOperation {
        let flags = NSEvent.modifierFlags
        if flags.contains(.option) { return .copy }
        if flags.contains(.command) { return .move }
        // Same disk (or same server) moves; anything else copies.
        let sameVolume = sources.allSatisfy { src in
            if src.isFileURL && folder.isFileURL { return src.volumeURL == folder.volumeURL }
            return !src.isFileURL && !folder.isFileURL && RemoteTarget(src)?.key == RemoteTarget(folder)?.key
        }
        if sameVolume && mask.contains(.move) { return .move }
        return .copy
    }

    static func perform(_ info: NSDraggingInfo, into folder: URL) -> Bool {
        let sources = urls(info)
        guard !sources.isEmpty else { return false }
        let op = operation(sources: sources, folder: folder, mask: info.draggingSourceOperationMask)
        if op == .move { FileQueue.shared.move(sources, to: folder) } else { FileQueue.shared.copy(sources, to: folder) }
        return true
    }
}
