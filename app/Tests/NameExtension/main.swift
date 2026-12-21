import Foundation

// Run with scripts/test.sh. Compiled together with app/Sources/NameExtension.swift only.

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

func keeping(_ old: String, _ new: String, folder: Bool = false) -> String? {
    if case .ask(_, _, let kept) = NameExtension.check(old: old, new: new, isFolder: folder) { return kept }
    return nil
}
func asks(_ old: String, _ new: String, folder: Bool = false) -> Bool { keeping(old, new, folder: folder) != nil }

// What counts as an extension.
check(NameExtension.of("a.zip") == "zip", "plain extension")
check(NameExtension.of("archiv.tar.gz") == "tar.gz", "tar.gz is one extension")
check(NameExtension.of("a.TAR.BZ2") == "TAR.BZ2", "compound in capitals")
check(NameExtension.of("a.b.gz") == "gz", "gz without tar is just gz")
check(NameExtension.of(".zshrc") == nil, "hidden file has none")
check(NameExtension.of(".zshrc.bak") == "bak", "hidden file with an extension")
check(NameExtension.of(".tar.gz") == "gz", "a hidden .tar is no inner name")
check(NameExtension.of("Verze 2.0 finál") == nil, "dot inside a name")
check(NameExtension.of("Verze 2.0") == nil, "version number is no extension")
check(NameExtension.of("v1.2.3") == nil, "dotted version")
check(NameExtension.of("část.001") == "001", "split archive part")
check(NameExtension.of("a.") == nil, "trailing dot")
check(NameExtension.of("noext") == nil, "no dot")
check(NameExtension.of("a.7z") == "7z", "digit and letter")
check(NameExtension.of("foto.jpeg") == "jpeg", "jpeg")

// Asking.
check(keeping("stary.zip", "zprava") == "zprava.zip", "removed extension is put back")
check(keeping("stary.zip", "zprava.txt") == "zprava.zip", "other extension is replaced by the old one")
check(keeping("stary.zip", "zprava.") == "zprava.zip", "trailing dot is dropped")
check(keeping("archiv.tar.gz", "novy.tar") == "novy.tar.gz", "tar.gz shortened to tar")
check(keeping("archiv.tar.gz", "novy") == "novy.tar.gz", "tar.gz removed")
check(keeping("archiv.tar.gz", "novy.gz") == "novy.tar.gz", "tar.gz cut to gz")
check(keeping("Verze 2.0.zip", "Verze 2.1") == "Verze 2.1.zip", "version in the new name is not its extension")
check(keeping(".zshrc.bak", "zshrc") == "zshrc.bak", "hidden name with an extension")
if case .ask(let old, let new, _) = NameExtension.check(old: "a.zip", new: "b.txt", isFolder: false) {
    check(old == "zip" && new == "txt", "verdict carries both extensions")
} else { check(false, "verdict carries both extensions") }
if case .ask(_, let new, _) = NameExtension.check(old: "a.zip", new: "b", isFolder: false) {
    check(new == nil, "removed extension has no new one")
} else { check(false, "removed extension has no new one") }

// Not asking.
check(!asks("stary.zip", "novy.zip"), "same extension")
check(!asks("stary.zip", "novy.ZIP"), "same extension in other case")
check(!asks("photo.JPG", "photo.jpg"), "only the case of the extension")
check(!asks("archiv.tar.gz", "novy.tar.gz"), "same compound extension")
check(!asks("stary.zip", "stary.zip"), "name not changed")
check(!asks("Složka.d", "Složka", folder: true), "folder")
check(!asks("bez", "bez.txt"), "file without an extension")
check(!asks(".zshrc", "zshrc"), "hidden file without an extension")
check(!asks("Verze 2.0 finál", "Verze 3"), "name with a dot inside")
check(!asks("Verze 2.0", "Verze 2.1"), "version numbers")

check(keeping("stary.zip", "stary") == "stary.zip", "keeping can give the old name back, which the caller treats as no change")

if failures > 0 { print("\(failures) failed"); exit(1) }
print("all passed")
