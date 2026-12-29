import Foundation

// Run with scripts/test.sh. Does a disk have a Trash (#116)? A new disk image is one that never had
// anything deleted, which says no at first. A share cannot be made here; its answer was tried by hand.
nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}
check(VolumeTrash.exists(for: FileManager.default.homeDirectoryForCurrentUser), "the start-up disk")
if CommandLine.arguments.count > 1 {
    check(VolumeTrash.exists(for: URL(fileURLWithPath: CommandLine.arguments[1])), "a new disk that never had a Trash")
}
exit(failures == 0 ? 0 : 1)
