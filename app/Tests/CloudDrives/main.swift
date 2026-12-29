import Foundation

// Run with scripts/test.sh. Names in ~/Library/CloudStorage.
nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}
check(CloudDrives.name("GoogleDrive-anna@example.com") == "Google Drive (anna@example.com)", "provider and account")
check(CloudDrives.name("Dropbox") == "Dropbox", "provider alone")
check(CloudDrives.name("-") == "-" && CloudDrives.name("--") == "--", "a name of hyphens is shown as it is (#181)")
exit(failures == 0 ? 0 : 1)
