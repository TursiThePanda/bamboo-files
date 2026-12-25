import Foundation

/// Every notification Bamboo posts to itself, in one place.
extension Notification.Name {
    static let togglePreview = Notification.Name("BambooTogglePreview")
    /// Get Info (⌘I) while the inspector is already shown: the pane flashes.
    static let revealInspector = Notification.Name("BambooRevealInspector")
    static let editPath = Notification.Name("BambooEditPath")
    /// Tags of files changed (object: Set<URL> of their folders); tabs showing them reload.
    static let tagsChanged = Notification.Name("BambooTagsChanged")
    /// A volume left the mount table and NSWorkspace did not say so, because its queue waits for a share
    /// that does not answer. object: the URL of the mount point. Posted on the main thread by VolumesStore.
    static let volumeGone = Notification.Name("BambooVolumeGone")
    /// Puts the keyboard in the search field of a tab (object: the TabModel).
    static let focusSearch = Notification.Name("BambooFocusSearch")
    /// A folder to open or files to reveal arrived from another app; a window should take it.
    static let externalOpen = Notification.Name("BambooExternalOpen")
    /// Bamboo changed something in this server folder (object: the folder URL); tabs showing it reload.
    static let remoteFolderChanged = Notification.Name("BambooRemoteFolderChanged")
    /// Files were moved: by Edit > Undo or Redo, or by a trash, move or rename in a window of the
    /// files (object: [FileUndo.Step], what was moved). The image viewer takes pictures that came
    /// back, or went, into its strip (BAM-152, BAM-153).
    static let filesMovedByUndo = Notification.Name("BambooFilesMovedByUndo")
}
