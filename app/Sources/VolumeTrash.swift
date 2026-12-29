import Foundation

/// Whether what is deleted from a disk can go to a Trash. Asks the disk: never on the main thread.
enum VolumeTrash {
    /// `url` is something that is there: for a missing item the answer is always no.
    static func exists(for url: URL) -> Bool {
        let fm = FileManager.default
        func ask(create: Bool) -> Bool {
            (try? fm.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: url, create: create)) != nil
        }
        // A disk that never had anything deleted says no at first, as if it were a share. Only the offer to
        // make the Trash tells them apart: a stick makes it (trashing would do the same), a share refuses.
        return ask(create: false) || ask(create: true)
    }
}
