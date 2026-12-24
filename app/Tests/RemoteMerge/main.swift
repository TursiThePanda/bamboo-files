import Foundation

// Run with scripts/test.sh. Compiled together with app/Sources/FolderMerge.swift and RemoteMerge.swift only.
// The merge of folders on a server, against a fake server: a move may take an item from the
// source only when it has arrived in the destination.

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

struct Boom: Error {}

/// A server as a dictionary: path -> content, folders as "<dir>". The same fake is the
/// source and the destination (one server), or two of them.
final class FakeServer: MergeStore {
    var items: [String: String]
    var removed: [String] = []
    /// Names listed by nobody (an unsafe name the client drops): they exist on the server all the same.
    var hidden: Set<String> = []
    var unlistable: Set<String> = []
    var uncheckable: Set<String> = []

    init(_ files: [String: String]) {
        items = files
        for path in files.keys {
            var p = (path as NSString).deletingLastPathComponent
            while p != "/" && !p.isEmpty { items[p] = "<dir>"; p = (p as NSString).deletingLastPathComponent }
        }
    }

    func names(_ folder: URL) throws -> [String] {
        if unlistable.contains(folder.path) { throw Boom() }
        let prefix = folder.path.hasSuffix("/") ? folder.path : folder.path + "/"
        return items.keys.filter { $0.hasPrefix(prefix) && !$0.dropFirst(prefix.count).contains("/") }
            .map { String($0.dropFirst(prefix.count)) }.filter { !hidden.contains($0) }
    }
    func exists(_ url: URL) throws -> Bool {
        if uncheckable.contains(url.path) { throw Boom() }
        return items[url.path] != nil
    }
    func isMergeableFolder(_ url: URL) -> Bool { items[url.path] == "<dir>" }
    func size(_ url: URL) -> Int64? { items[url.path].flatMap { $0 == "<dir>" ? nil : Int64($0.utf8.count) } }
    func remove(_ url: URL) throws {
        removed.append(url.path)
        for key in items.keys where key == url.path || key.hasPrefix(url.path + "/") { items[key] = nil }
    }
    /// Like a real server: looks at everything in the folder, also what names() leaves out.
    func removeIfEmpty(_ folder: URL) {
        let prefix = folder.path + "/"
        if !items.keys.contains(where: { $0.hasPrefix(prefix) }) { try? remove(folder) }
    }
    /// Content of everything under a folder, relative.
    func tree(_ root: String) -> [String: String] {
        var out: [String: String] = [:]
        for (k, v) in items where k.hasPrefix(root + "/") { out[String(k.dropFirst(root.count + 1))] = v }
        return out
    }
}

func url(_ path: String) -> URL { URL(string: "sftp://host" + path)! }

/// One merge of /src/Folder into /dst/Folder on one fake server.
final class Run {
    let server: FakeServer
    var move: Bool
    var decisions: [String: FolderMerge.Decision] = [:]
    var failNames: Set<String> = []
    /// Reports success but writes nothing / writes half.
    var ghostNames: Set<String> = []
    var truncatedNames: Set<String> = []
    /// Arrives, but something in it stays in the source (a link that was left out).
    var stayNames: Set<String> = []
    /// exists() of these paths fails: the connection dropped.
    var uncheckable: Set<String> { get { server.uncheckable } set { server.uncheckable = newValue } }
    /// A rename on one server: the item moves, the source is gone.
    var renames = false
    var left: [String] = []
    var asked: [String] = []

    init(move: Bool, src: [String: String], dst: [String: String]) {
        var all: [String: String] = [:]
        for (k, v) in src { all["/src/Folder/" + k] = v }
        for (k, v) in dst { all["/dst/Folder/" + k] = v }
        all["/src/Folder"] = "<dir>"
        all["/dst/Folder"] = "<dir>"
        server = FakeServer(all)
        self.move = move
    }

    func write(_ s: URL, _ d: URL) throws -> RemoteMerge.Sent {
        let name = s.lastPathComponent
        let copied = RemoteMerge.Sent.copied { [unowned self] in
            if stayNames.contains(name) { throw Boom() }
            try server.remove(s)
        }
        if failNames.contains(name) { throw Boom() }
        if ghostNames.contains(name) { return copied }
        let content = server.items[s.path] ?? ""
        if truncatedNames.contains(name) { server.items[d.path] = String(content.dropLast()); return copied }
        if renames {
            for key in server.items.keys where key == s.path || key.hasPrefix(s.path + "/") {
                server.items[d.path + key.dropFirst(s.path.count)] = server.items[key]
                server.items[key] = nil
            }
            return .moved
        }
        for key in server.items.keys where key == s.path || key.hasPrefix(s.path + "/") {
            server.items[d.path + key.dropFirst(s.path.count)] = server.items[key]
        }
        return copied
    }

    func run() -> FolderMerge.Result {
        let hooks = RemoteMerge.hooks(
            move: move,
            store: { [unowned self] _ in server },
            transfer: RemoteMerge.Move(
                copy: { [unowned self] s, d in try write(s, d) },
                replace: { [unowned self] s, d in
                    server.items[d.path] = nil
                    return try write(s, d)
                }),
            isCancelled: { false },
            decide: { [unowned self] s, _ in
                asked.append(s.lastPathComponent)
                return decisions[s.lastPathComponent] ?? .skip
            },
            unique: { $0.deletingLastPathComponent().appendingPathComponent("copy of " + $0.lastPathComponent) },
            left: { [unowned self] s in left.append(s.lastPathComponent) })
        return FolderMerge.merge(url("/src/Folder"), into: url("/dst/Folder"), move: move, hooks: hooks)
    }
}

// Copy: everything new arrives, the destination's own files stay, the source is not touched.
do {
    let r = Run(move: false, src: ["new.txt": "n", "sub/a.txt": "A"], dst: ["mine.txt": "m", "sub/b.txt": "B"])
    let before = r.server.tree("/src/Folder")
    let result = r.run()
    check(result.complete && result.errors.isEmpty, "copy: merge completes")
    check(r.server.tree("/dst/Folder") == ["mine.txt": "m", "new.txt": "n", "sub": "<dir>", "sub/a.txt": "A", "sub/b.txt": "B"], "copy: destination keeps its files and gains the new ones")
    check(r.server.tree("/src/Folder") == before && r.server.removed.isEmpty, "copy: nothing is removed from the source")
}

// Move: what arrived is removed from the source, the folder when it is empty.
do {
    let r = Run(move: true, src: ["new.txt": "n", "sub/a.txt": "A"], dst: ["mine.txt": "m", "sub/b.txt": "B"])
    let result = r.run()
    check(result.complete && result.errors.isEmpty, "move: merge completes")
    check(r.server.tree("/dst/Folder")["sub/a.txt"] == "A" && r.server.tree("/dst/Folder")["mine.txt"] == "m", "move: destination right")
    check(r.server.items["/src/Folder"] == nil, "move: the emptied source folder is gone")
    check(r.server.items["/dst/Folder"] != nil, "move: the destination folder is untouched")
}

// Move: an item that "arrived" but is not there, or not whole, stays in the source.
do {
    let r = Run(move: true, src: ["ok.txt": "fine", "ghost.txt": "gone", "short.txt": "truncate", "boom.txt": "bad"], dst: [:])
    r.ghostNames = ["ghost.txt"]; r.truncatedNames = ["short.txt"]; r.failNames = ["boom.txt"]
    let result = r.run()
    check(!result.complete && result.errors.count == 3, "move: three items that did not arrive are reported")
    check(r.server.tree("/src/Folder") == ["ghost.txt": "gone", "short.txt": "truncate", "boom.txt": "bad"], "move: only the arrived item left the source")
    check(r.server.removed == ["/src/Folder/ok.txt"], "move: nothing else was removed from the server")
    check(Set(r.left) == ["ghost.txt", "short.txt", "boom.txt"], "move: items that stayed are reported as left (for the progress total)")
}

// Move: skipped items and the folders above them stay; Replace takes the new one and the old goes.
do {
    let r = Run(move: true, src: ["same.txt": "from-src", "rep.txt": "new!", "sub/same2.txt": "s2", "sub/x.txt": "X"],
                dst: ["same.txt": "from-dst", "rep.txt": "old", "sub/same2.txt": "d2"])
    r.decisions = ["rep.txt": .replace]
    let result = r.run()
    check(!result.complete, "move: a skipped item makes the merge incomplete")
    check(r.server.tree("/src/Folder") == ["same.txt": "from-src", "sub": "<dir>", "sub/same2.txt": "s2"], "move: skipped items and their folders stay in the source")
    check(r.server.tree("/dst/Folder")["rep.txt"] == "new!" && r.server.tree("/dst/Folder")["same.txt"] == "from-dst", "move: replaced, and the skipped one untouched")
    check(r.left.sorted() == ["same.txt", "same2.txt"], "move: skipped items are reported as left")
}

// Move: a failed replace leaves both the source item and the old destination item.
do {
    let r = Run(move: true, src: ["rep.txt": "new!"], dst: ["rep.txt": "old"])
    r.decisions = ["rep.txt": .replace]
    r.ghostNames = ["rep.txt"]
    let result = r.run()
    check(!result.complete && result.errors.count == 1, "move: a replace that did not arrive is reported")
    check(r.server.tree("/src/Folder") == ["rep.txt": "new!"], "move: and the source item stays")
}

// Move: a name the client does not list is still in the folder: the folder is not removed with it.
do {
    let r = Run(move: true, src: ["a.txt": "A", "-odd": "hidden"], dst: [:])
    r.server.hidden = ["-odd"]
    let result = r.run()
    check(result.complete, "move: the listed items arrive")
    check(r.server.items["/src/Folder/-odd"] == "hidden" && r.server.items["/src/Folder"] != nil, "move: a folder with an unlisted name is not removed")
}

// Move on one server (a rename): the source is already gone, nothing is removed afterwards.
do {
    let r = Run(move: true, src: ["a.txt": "A", "sub/b.txt": "B"], dst: ["sub/c.txt": "C"])
    r.renames = true
    let result = r.run()
    check(result.complete && result.errors.isEmpty, "rename: merge completes")
    check(r.server.tree("/dst/Folder") == ["a.txt": "A", "sub": "<dir>", "sub/b.txt": "B", "sub/c.txt": "C"], "rename: destination right")
    check(Set(r.server.removed) == ["/src/Folder", "/src/Folder/sub"], "rename: only the emptied folders are removed, never an item")
}

// A folder that cannot be listed is reported and left alone; the rest goes on.
do {
    let r = Run(move: true, src: ["a.txt": "A", "bad/x.txt": "X"], dst: ["bad/y.txt": "Y"])
    r.server.unlistable = ["/src/Folder/bad"]
    let result = r.run()
    check(!result.complete && result.errors.count == 1, "unlistable folder is reported")
    check(r.server.tree("/src/Folder") == ["bad": "<dir>", "bad/x.txt": "X"], "unlistable folder: its items stay in the source")
    check(r.left.contains("bad"), "unlistable folder: reported as left")
}

// An item that did not leave the source whole is reported, and the folder above it stays.
do {
    let r = Run(move: true, src: ["a.txt": "A", "pack/x.txt": "X"], dst: [:])
    r.stayNames = ["pack"]
    let result = r.run()
    check(!result.complete && result.errors.count == 1, "move: an item that partly stayed is reported")
    check(r.server.tree("/src/Folder") == ["pack": "<dir>", "pack/x.txt": "X"], "move: and it is still in the source")
}

// It cannot be found out whether the name is taken: nothing is written over, nothing leaves the source (#63).
for move in [false, true] {
    let r = Run(move: move, src: ["a.txt": "new", "b.txt": "B"], dst: ["a.txt": "old"])
    r.uncheckable = ["/dst/Folder/a.txt"]
    let result = r.run()
    check(!result.complete && result.errors.count == 1, "a check that failed is an error, not a free name (\(move ? "move" : "copy"))")
    check(r.server.tree("/dst/Folder") == ["a.txt": "old", "b.txt": "B"], "the item there is untouched, the rest arrives")
    check(r.server.tree("/src/Folder")["a.txt"] == "new", "and the source item stays")
}

if failures > 0 { print("\(failures) FAILED"); exit(1) }
print("all ok")
