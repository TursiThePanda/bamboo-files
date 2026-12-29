import Foundation

// Run with scripts/test.sh. How a copy from a server walks a folder tree (RemoteTree), against a fake
// server that is a dictionary of folders. No real server is involved.

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

/// A server that is a dictionary: folder path -> names inside ("/" ends a folder, "~" is a link to the
/// folder `links` names, as SFTPClient.list() hands links over: shown as their target, wasLink set).
final class FakeClient: RemoteClient, @unchecked Sendable {
    var tree: [String: [String]]
    var links: [String: String] = [:]
    var hasPermissions: Bool { true }
    private(set) var lists = 0
    /// Files handed over by download(), in order.
    private(set) var downloads: [String] = []
    /// download() of this path fails.
    var failDownload: String?
    /// download() of these paths leaves half a file and the server's refusal.
    var refuse: Set<String> = []
    /// Folders that exist and cannot be listed.
    var locked: Set<String> = []
    /// download() of these paths ends early and says nothing about it.
    var short: Set<String> = []
    /// A size other than 10 for these paths.
    var sizes: [String: UInt64] = [:]
    var sizesAreExact = true
    /// realPath() of this path fails.
    var failRealPath: String?
    /// Past this many listings the walk is called runaway.
    var limit = Int.max

    init(_ tree: [String: [String]]) { self.tree = tree }

    /// Follows links anywhere in the path, as a server does.
    private func resolve(_ path: String) -> String {
        var path = path
        var hops = 0
        while hops < 1000, let (link, target) = links.first(where: { path == $0.key || path.hasPrefix($0.key + "/") }) {
            path = target + path.dropFirst(link.count)
            hops += 1
        }
        return path
    }

    func list(_ path: String) throws -> [RemoteEntry] {
        lists += 1
        if lists > limit { throw RemoteError.unexpected("runaway") }
        guard let names = tree[resolve(path)] else { throw RemoteError.status(2, "No such file") }
        return names.map { raw in
            var a = RemoteAttributes()
            var name = raw
            if raw.hasSuffix("/") { name.removeLast(); a.permissions = 0o040755 }
            else if raw.hasSuffix("~") {
                name.removeLast(); a.permissions = 0o120777
                var target = RemoteAttributes(); target.permissions = 0o040755
                return RemoteEntry(name: name, longName: "", attributes: a).showingTarget(target)
            }
            else { a.permissions = 0o100644; a.size = sizes[path + "/" + name] ?? 10 }
            return RemoteEntry(name: name, longName: "", attributes: a)
        }
    }
    func stat(_ path: String) throws -> RemoteAttributes {
        var a = RemoteAttributes()
        if tree[resolve(path)] != nil || locked.contains(path) { a.permissions = 0o040755 } else { a.permissions = 0o100644; a.size = sizes[path] ?? 10 }
        return a
    }
    func realPath(_ path: String) throws -> String {
        if path == failRealPath { throw RemoteError.status(3, "Permission denied") }
        return resolve(path)
    }
    func makeDirectory(_ path: String) throws {}
    func createEmptyFile(_ path: String) throws {}
    func removeRecursively(_ path: String) throws {}
    func removeEmptyDirectory(_ path: String) throws {}
    func rename(_ from: String, to: String) throws {}
    func setPermissions(_ path: String, _ mode: UInt32) throws {}
    func download(_ remote: String, to local: URL, progress: (Int64) -> Bool) throws {
        if remote == failDownload { throw RemoteError.connection("connection lost") }
        if refuse.contains(remote) {
            try Data("half".utf8).write(to: local)
            throw RemoteError.status(2, "No such file")
        }
        downloads.append(remote)
        try Data(repeating: 0x78, count: short.contains(remote) ? 4 : 10).write(to: local)
    }
    func upload(_ local: URL, to remote: String, mode: UInt32, progress: (Int64) -> Bool) throws {}
}

func scratch() -> URL {
    let dir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory()).appendingPathComponent("bamboo-remotetree-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

func hooks() -> RemoteTree.DownloadHooks {
    RemoteTree.DownloadHooks(isCancelled: { false }, progress: nil, fileDone: nil, finish: { _, _ in })
}

// MARK: a link back into the folder is found before anything is fetched

func isLoop(_ error: Error) -> Bool { error is RemoteTree.LinkLoop }

// A folder that holds a link to itself: refused by the look, which fetches nothing and is short.
do {
    let c = FakeClient(["/d": ["a.txt", "b.txt", "loop~"]])
    c.links = ["/d/loop": "/d"]
    var loop = false
    do { _ = try RemoteTree.size(c, "/d") } catch { loop = isLoop(error) }
    check(loop, "a link to the parent is a loop")
    check(c.downloads.isEmpty && c.lists == 1, "and the look fetched nothing and listed one folder (\(c.lists))")
}

// A link deeper down that points at an upper folder.
do {
    let c = FakeClient(["/d": ["sub/", "a.txt"], "/d/sub": ["up~"]])
    c.links = ["/d/sub/up": "/d"]
    var loop = false
    do { _ = try RemoteTree.size(c, "/d") } catch { loop = isLoop(error) }
    check(loop, "a link two levels down to the top folder is a loop")
}

// A link to the folder it lies in.
do {
    let c = FakeClient(["/d": ["sub/", "a.txt"], "/d/sub": ["me~"]])
    c.links = ["/d/sub/me": "/d/sub"]
    var loop = false
    do { _ = try RemoteTree.size(c, "/d") } catch { loop = isLoop(error) }
    check(loop, "a link to its own folder is a loop")
}

// Two folders with links to each other: no folder is the parent of the other, still a loop.
do {
    let c = FakeClient(["/r": ["a/", "b/"], "/r/a": ["x.txt", "tob~"], "/r/b": ["y.txt", "toa~"]])
    c.links = ["/r/a/tob": "/r/b", "/r/b/toa": "/r/a"]
    var loop = false
    do { _ = try RemoteTree.size(c, "/r") } catch { loop = isLoop(error) }
    check(loop, "two folders linking to each other are a loop")
    check(c.lists < 20, "and the look ends soon (\(c.lists) listings)")
}

// Two links to the parent beside each other used to make the walk grow with every level.
do {
    let c = FakeClient(["/d": ["real/", "up1~", "up2~", "f.txt"], "/d/real": ["x.txt"]])
    c.links = ["/d/up1": "/d", "/d/up2": "/d"]
    c.limit = 1000
    var loop = false
    do { _ = try RemoteTree.size(c, "/d") } catch { loop = isLoop(error) }
    check(loop && c.lists < 10, "two links to the parent: refused at once (\(c.lists) listings)")
}

// A link to a sibling folder is not a loop: it is counted, and it downloads.
do {
    let c = FakeClient(["/d": ["real/", "alias~", "f.txt"], "/d/real": ["x.txt", "y.txt"]])
    c.links = ["/d/alias": "/d/real"]
    check((try? RemoteTree.size(c, "/d")) == 50, "a link to a sibling folder: its files are counted (\((try? RemoteTree.size(c, "/d")) ?? -1))")
    let out = scratch()
    defer { try? FileManager.default.removeItem(at: out) }
    let target = out.appendingPathComponent("d")
    try RemoteTree.download(c, "/d", target, hooks())
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: target.appendingPathComponent("alias").path)) ?? []).sorted()
    check(names == ["x.txt", "y.txt"], "and the copy holds it (\(names))")
}

// A link to a sibling folder, and one to a folder further up the siblings' side.
do {
    let c = FakeClient(["/d": ["a/", "b/"], "/d/a": ["tob~", "x.txt"], "/d/b": ["y.txt"]])
    c.links = ["/d/a/tob": "/d/b"]
    check((try? RemoteTree.size(c, "/d")) == 30, "a link from one folder to another folder beside it is fine")
}

// A link chosen on its own that leads into a folder tree: the start is its target.
do {
    let c = FakeClient(["/d": ["a.txt", "sub/"], "/d/sub": ["b.txt"], "/l": ["x"]])
    c.links = ["/start": "/d"]
    check((try? RemoteTree.size(c, "/start")) == 20, "a link picked on its own is followed")
}

// Links to files are not folders.
do {
    let c = FakeClient(["/d": ["a.txt", "b.txt"]])
    check((try? RemoteTree.size(c, "/d")) == 20, "files are counted")
}

// The look can be cancelled, and that is not an error of the item.
do {
    let c = FakeClient(["/d": ["a.txt", "sub/"], "/d/sub": ["b.txt"]])
    var cancelled = false
    do { _ = try RemoteTree.size(c, "/d", isCancelled: { true }) } catch { cancelled = error is RemoteTree.Cancelled }
    check(cancelled && c.lists == 0, "a cancelled look stops with Cancelled before listing (\(c.lists))")
}

// A link whose real path cannot be had is named.
do {
    let c = FakeClient(["/d": ["l~"]])
    c.links = ["/d/l": "/x"]
    c.failRealPath = "/d/l"
    var text = ""
    do { _ = try RemoteTree.size(c, "/d") } catch { text = error.localizedDescription }
    check(text.contains("/d/l"), "a link whose target cannot be found is named (\(text))")
}

// The depth guard stays for servers that give no real paths.
do {
    var path = ""
    for _ in 0..<(RemoteTree.maxDepth + 1) { path += "/a" }
    check((try? RemoteTree.checkDepth(path)) == nil, "a path deeper than the limit is refused")
}

// MARK: a copy that fails halfway

// The walk leaves what arrived (the app says so and where it lies; whether to remove it is for the user).
do {
    let c = FakeClient(["/d": ["a.txt", "b.txt", "c.txt"]])
    c.failDownload = "/d/c.txt"
    let out = scratch()
    defer { try? FileManager.default.removeItem(at: out) }
    let target = out.appendingPathComponent("d")
    var failed = false
    do { try RemoteTree.download(c, "/d", target, hooks()) } catch { failed = true }
    let names = ((try? FileManager.default.contentsOfDirectory(atPath: target.path)) ?? []).sorted()
    check(failed && names == ["a.txt", "b.txt"], "a download that fails keeps the files that arrived (\(names))")
}

// One item the server refuses (a link that points nowhere): the rest is copied, it is named (#66).
do {
    let c = FakeClient(["/d": ["a.txt", "dead.txt", "locked/", "sub/", "z.txt"], "/d/sub": ["dead2.txt", "y.txt"]])
    c.refuse = ["/d/dead.txt", "/d/sub/dead2.txt"]
    c.locked = ["/d/locked"]
    check((try? RemoteTree.size(c, "/d")) == 50, "the look counts what it can read")
    let out = scratch()
    defer { try? FileManager.default.removeItem(at: out) }
    let target = out.appendingPathComponent("d")
    let items = try RemoteTree.download(c, "/d", target, hooks())
    let names = ((try? FileManager.default.subpathsOfDirectory(atPath: target.path)) ?? []).sorted()
    check(names == ["a.txt", "sub", "sub/y.txt", "z.txt"], "the rest arrived and no half file stays (\(names))")
    check(items.left.sorted() == ["/d/dead.txt", "/d/locked", "/d/sub/dead2.txt"], "the refused ones are reported (\(items.left))")
    check(items.reasons["/d/dead.txt"]?.isEmpty == false, "with the reason")
    check(!items.files.contains("/d/dead.txt"), "and a move does not take them away")
}
// Chosen on its own, a refused item is an error as before; so is a lost connection inside a folder.
do {
    let c = FakeClient(["/d": ["a.txt"]])
    c.refuse = ["/x.txt"]
    let out = scratch()
    defer { try? FileManager.default.removeItem(at: out) }
    check((try? RemoteTree.download(c, "/x.txt", out.appendingPathComponent("x.txt"), hooks())) == nil, "a refused item chosen on its own is an error")
}
check(!RemoteTree.isOfOneItem(RemoteError.connection("x")) && !RemoteTree.isOfOneItem(RemoteError.status(7, "")) && !RemoteTree.isOfOneItem(CocoaError(.fileWriteOutOfSpace)),
      "a lost connection and a full disk end the walk")

// MARK: what a move may take away afterwards (#62)

// Report.txt and report.txt are one name on a Mac's disk: the first stays, the second is reported.
do {
    let c = FakeClient(["/d": ["Report.txt", "report.txt", "z.txt"]])
    let out = scratch()
    defer { try? FileManager.default.removeItem(at: out) }
    let sensitive = (try? out.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]))?.volumeSupportsCaseSensitiveNames ?? false
    let items = try RemoteTree.download(c, "/d", out.appendingPathComponent("d"), hooks())
    if sensitive {
        check(items.left.isEmpty, "a disk that tells the names apart takes both")
    } else {
        check(items.left == ["/d/report.txt"] && c.downloads == ["/d/Report.txt", "/d/z.txt"], "names that differ only in case: the second is not written over the first (\(items.left))")
    }
    check(items.files.contains("/d/Report.txt") && items.folders == ["/d"], "and what arrived is listed")
}

// A link to a folder: the link is taken away, never what it leads to.
do {
    let c = FakeClient(["/d": ["a.txt", "l~"], "/x": ["far.txt"]])
    c.links = ["/d/l": "/x"]
    let out = scratch()
    defer { try? FileManager.default.removeItem(at: out) }
    let items = try RemoteTree.download(c, "/d", out.appendingPathComponent("d"), hooks())
    check(items.files == ["/d/a.txt", "/d/l"] && items.folders == ["/d"], "a link to a folder counts as the link alone (\(items.files))")
}

// MARK: a file that did not arrive whole stays in the source (#128)
do {
    let c = FakeClient(["/d": ["a.txt", "cut.txt"]])
    c.short = ["/d/cut.txt"]
    let out = scratch()
    defer { try? FileManager.default.removeItem(at: out) }
    let items = try RemoteTree.download(c, "/d", out.appendingPathComponent("d"), hooks())
    check(items.files == ["/d/a.txt"] && items.left == ["/d/cut.txt"], "a file cut off in a folder is left in the source (\(items.files), \(items.left))")
    check(!SourceItems.isThere(out.appendingPathComponent("d/cut.txt")), "and the half does not stay under its name")
    var threw = false
    do { try RemoteTree.download(c, "/d/cut.txt", out.appendingPathComponent("one.txt"), hooks()) } catch { threw = true }
    check(threw, "a file cut off on its own is an error")
    c.sizesAreExact = false
    check((try? RemoteTree.download(c, "/d/cut.txt", out.appendingPathComponent("two.txt"), hooks()))?.files == ["/d/cut.txt"], "a phone's remembered size is not held against the file")
}

// MARK: sizes no file can have (#140)
do {
    let c = FakeClient(["/d": ["a", "b", "c"]])
    c.sizes = ["/d/a": .max, "/d/b": UInt64(Int64.max), "/d/c": UInt64(Int64.max)]
    check(try RemoteTree.size(c, "/d") == .max, "sizes past the largest number are capped, not added")
    c.sizes = ["/d/a": 1 << 63, "/d/b": 1, "/d/c": 2]
    check(try RemoteTree.size(c, "/d") == 3, "a size of 2^63 counts as not known")
    check(try RemoteTree.size(c, "/d/a") == 0, "also for one file")
}

exit(failures == 0 ? 0 : 1)
