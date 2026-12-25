import Foundation

// Run with scripts/test.sh. Numbers in names of files and folders (#58).

nonisolated(unsafe) var failures = 0
func check(_ name: String, folder: Bool, _ expected: String, line: Int = #line) {
    let got = NumberedName.with(name, isFolder: folder, insert: " 2")
    if got == expected { print("ok   \(name) -> \(got)") } else { failures += 1; print("FAIL \(name): \(got), expected \(expected) (line \(line))") }
}
check("photo.jpg", folder: false, "photo 2.jpg")
check("README", folder: false, "README 2")
check(".zshrc", folder: false, ".zshrc 2")
check("archive.tar.gz", folder: false, "archive.tar 2.gz")
check("release 1.5", folder: true, "release 1.5 2")
check("2026.12.25", folder: true, "2026.12.25 2")
check("Photos", folder: true, "Photos 2")
check("Tool.app", folder: true, "Tool 2.app")
check("letter.rtfd", folder: true, "letter 2.rtfd")
check("release 1.5", folder: false, "release 1 2.5")
if failures > 0 { print("\(failures) failed"); exit(1) }
print("numbered names: all passed")
