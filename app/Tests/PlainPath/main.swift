import Foundation

// URL.plainPath and URL.plainURL give what standardizedFileURL gives, without asking the disk.
var failed = 0
@MainActor func check(_ ok: Bool, _ text: String) { if ok { print("ok   \(text)") } else { print("FAIL \(text)"); failed += 1 } }

let home = FileManager.default.homeDirectoryForCurrentUser.path, tmp = NSTemporaryDirectory()
let paths = ["/", "/tmp", "/private/tmp", "/private/tmp/", "/var/folders", "/private/var/folders", "/etc/hosts", "/private/etc/hosts", home, home + "/",
             home + "/Library/../Documents", home + "/./Desktop/", "/Applications/Safari.app", "/Applications/Safari.app/", "/System/Volumes/Data", "/Volumes",
             "/usr/share/../bin/./ls", tmp, tmp + "x/../y", "/private", "/private/", "/privatex/tmp", home + "/.Trash", "/nonexistent/a/../b", "/tmp/../etc",
             "/a b/č ř/x.txt", "/Volumes/nothere/x/", "/..", "/a//b///c", "/a/b/.", "/Users/Shared/"]
for path in paths {
    var same = true
    for url in [URL(fileURLWithPath: path), URL(fileURLWithPath: path, isDirectory: true), URL(fileURLWithPath: path, isDirectory: false)] {
        let old = url.standardizedFileURL
        if old.path != url.plainPath || old != url.plainURL || old.absoluteString != url.plainURL.absoluteString {
            same = false
            print("     \(old.absoluteString) is \(url.plainURL.absoluteString) the new way")
        }
    }
    check(same, "\(path) as standardizedFileURL writes it")
}
check(URL(string: "sftp://host/a/../b")!.plainPath == "/a/../b", "an address that is no file is left as it is")
if failed > 0 { print("\(failed) failed"); exit(1) }
