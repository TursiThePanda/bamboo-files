import Foundation

// Run with scripts/test.sh. Compiled together with app/Sources/FolderMerge.swift only.

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}

struct Boom: Error {}
nonisolated(unsafe) let fm = FileManager.default   // the tests run on one thread
// Under the folder the runner gives (a sandbox does not allow the system temporary folder).
let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory()).appendingPathComponent("bamboo-merge-\(UUID().uuidString)")
try fm.createDirectory(at: root, withIntermediateDirectories: true)
atexit { try? fm.removeItem(at: root) }   // also runs at exit(); a defer does not

/// Every file and folder under `url` with its content, as a dictionary: the state of a tree.
func snapshot(_ url: URL) -> [String: String] {
    var out: [String: String] = [:]
    guard let e = fm.enumerator(atPath: url.path) else { return out }
    for case let rel as String in e {
        let path = url.appendingPathComponent(rel)
        var isDir: ObjCBool = false
        fm.fileExists(atPath: path.path, isDirectory: &isDir)
        out[rel] = isDir.boolValue ? "<dir>" : (try? String(contentsOf: path, encoding: .utf8)) ?? "?"
    }
    return out
}

func make(_ base: URL, _ files: [String: String]) throws {
    try fm.createDirectory(at: base, withIntermediateDirectories: true)
    for (rel, text) in files {
        let url = base.appendingPathComponent(rel)
        if text == "<dir>" { try fm.createDirectory(at: url, withIntermediateDirectories: true); continue }
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
}

/// One merge run with real files and the bookkeeping the job keeps for Undo.
final class Run {
    let src: URL, dst: URL, trash: URL
    var move: Bool
    var decisions: [String: FolderMerge.Decision] = [:]   // by file name
    var failNames: Set<String> = []
    var cancelAfter: Int?
    var placed: [(from: URL, to: URL)] = []
    var replaced: [(from: URL, to: URL)] = []   // (original place, where it went)
    var left: [URL] = []
    var emptied: [FolderMerge.EmptiedFolder] = []
    var asked: [String] = []
    var cancelFlag = false

    init(_ name: String, move: Bool, src: [String: String], dst: [String: String]) throws {
        let base = root.appendingPathComponent(name)
        self.src = base.appendingPathComponent("src/Folder")
        self.dst = base.appendingPathComponent("dst/Folder")
        trash = base.appendingPathComponent("trash")
        self.move = move
        try make(self.src, src)
        try make(self.dst, dst)
        try fm.createDirectory(at: trash, withIntermediateDirectories: true)
    }

    func put(_ s: URL, _ d: URL) throws {
        if failNames.contains(s.lastPathComponent) { throw Boom() }
        if move { try fm.moveItem(at: s, to: d) } else { try fm.copyItem(at: s, to: d) }
    }

    func run() -> FolderMerge.Result {
        let hooks = FolderMerge.Hooks(
            isCancelled: { [unowned self] in cancelFlag },
            isMergeable: { FolderMerge.isMergeableFolder($0) },
            decide: { [unowned self] s, _ in
                asked.append(s.lastPathComponent)
                return decisions[s.lastPathComponent] ?? .skip
            },
            transfer: { [unowned self] s, d in
                try put(s, d)
                if let n = cancelAfter, placed.count + 1 >= n { cancelFlag = true }
            },
            replace: { [unowned self] s, d in
                let old = trash.appendingPathComponent(UUID().uuidString)
                try fm.moveItem(at: d, to: old)
                replaced.append((d, old))
                try put(s, d)
            },
            unique: { url in url.deletingLastPathComponent().appendingPathComponent("copy of " + url.lastPathComponent) },
            same: { _, _ in false },
            placed: { [unowned self] s, d in placed.append((s, d)) },
            left: { [unowned self] s in left.append(s) },
            emptied: { [unowned self] in emptied.append($0) })
        return FolderMerge.merge(src, into: dst, move: move, hooks: hooks)
    }

    /// Undo as the app does it: a copy trashes what it made; a move puts it back; then the
    /// replaced items come back.
    func undo() throws {
        for p in placed.reversed() {
            if move { try fm.createDirectory(at: p.from.deletingLastPathComponent(), withIntermediateDirectories: true); try fm.moveItem(at: p.to, to: p.from) }
            else { try fm.removeItem(at: p.to) }
        }
        for r in replaced.reversed() { try fm.moveItem(at: r.to, to: r.from) }
    }
}

// Files only in the destination stay; new ones arrive; a nested folder is merged, not replaced.
do {
    let r = try Run("basic", move: false,
        src: ["new.txt": "n", "sub/a.txt": "A", "sub/deep/x.txt": "X", "fresh/f.txt": "F"],
        dst: ["only-here.txt": "keep", "sub/b.txt": "B", "sub/deep/y.txt": "Y"])
    let result = r.run()
    check(result.complete && result.errors.isEmpty && !result.cancelled, "merge completes")
    check(snapshot(r.dst) == ["only-here.txt": "keep", "new.txt": "n", "sub": "<dir>", "sub/a.txt": "A", "sub/b.txt": "B",
                              "sub/deep": "<dir>", "sub/deep/x.txt": "X", "sub/deep/y.txt": "Y", "fresh": "<dir>", "fresh/f.txt": "F"],
          "destination keeps its own files and gains the new ones")
    check(snapshot(r.src)["new.txt"] == "n", "a copy leaves the source whole")
    check(r.asked.isEmpty, "no questions without conflicts")
    check(r.placed.map { $0.to.lastPathComponent }.sorted() == ["a.txt", "fresh", "new.txt", "x.txt"],
          "only new items are recorded, not folders that were already there")
}

// MOVE: a skipped item stays in the source, with the folders above it; the rest is gone from it.
do {
    let r = try Run("skip", move: true,
        src: ["new.txt": "n", "same.txt": "from-src", "sub/a.txt": "A", "sub/same2.txt": "src2"],
        dst: ["same.txt": "from-dst", "sub/same2.txt": "dst2", "other.txt": "o"])
    let result = r.run()
    check(!result.complete, "a skipped item makes the merge incomplete")
    check(snapshot(r.src) == ["same.txt": "from-src", "sub": "<dir>", "sub/same2.txt": "src2"],
          "move: skipped files stay in the source, everything copied is gone")
    check(snapshot(r.dst)["same.txt"] == "from-dst" && snapshot(r.dst)["sub/same2.txt"] == "dst2", "skipped: destination files untouched")
    check(snapshot(r.dst)["new.txt"] == "n" && snapshot(r.dst)["sub/a.txt"] == "A", "the rest arrived")
    check(Set(r.left.map(\.lastPathComponent)) == ["same.txt", "same2.txt"], "skipped items are reported as left")
}

// MOVE: a source folder with nothing left is removed; one with something left is not.
do {
    let r = try Run("empty", move: true, src: ["sub/a.txt": "A", "b.txt": "B"], dst: ["other.txt": "o"])
    _ = r.run()
    check(!fm.fileExists(atPath: r.src.path), "move: a fully merged source folder is removed")
}

// MOVE: cancelled in the middle: what did not arrive stays in the source.
do {
    let r = try Run("cancel", move: true,
        src: ["a.txt": "A", "b.txt": "B", "c.txt": "C", "d.txt": "D"], dst: ["z.txt": "Z"])
    r.cancelAfter = 2
    let result = r.run()
    check(result.cancelled, "cancel is reported")
    check(snapshot(r.src) == ["c.txt": "C", "d.txt": "D"], "cancel: the items not yet transferred stay in the source")
    check(snapshot(r.dst) == ["z.txt": "Z", "a.txt": "A", "b.txt": "B"], "cancel: only transferred items are in the destination")
    try r.undo()
    check(snapshot(r.dst) == ["z.txt": "Z"] && snapshot(r.src).count == 4, "cancel: undo restores both sides")
}

// Cancel from the dialog (decision .cancel) on a conflict.
do {
    let r = try Run("cancel-dialog", move: true, src: ["a.txt": "A", "b.txt": "B"], dst: ["b.txt": "old"])
    r.decisions["b.txt"] = .cancel
    let result = r.run()
    check(result.cancelled, "cancel in the dialog stops the merge")
    check(snapshot(r.src) == ["b.txt": "B"] && snapshot(r.dst) == ["b.txt": "old", "a.txt": "A"], "cancel in the dialog: the conflicting item stays")
}

// MOVE: an item that fails to transfer stays in the source and is reported.
do {
    let r = try Run("fail", move: true, src: ["ok.txt": "1", "bad.txt": "2", "sub/bad.txt": "3", "sub/ok2.txt": "4"], dst: ["sub/keep.txt": "k"])
    r.failNames = ["bad.txt"]
    let result = r.run()
    check(result.errors.count == 2 && !result.complete, "failures are reported")
    check(snapshot(r.src) == ["bad.txt": "2", "sub": "<dir>", "sub/bad.txt": "3"], "move: failed items stay in the source")
}

// Replace and Keep Both, and Undo of the whole merge (a move and a copy).
for move in [true, false] {
    let label = move ? "move" : "copy"
    let r = try Run("undo-\(label)", move: move,
        src: ["new.txt": "n", "rep.txt": "src-rep", "both.txt": "src-both", "skip.txt": "src-skip", "sub/x.txt": "X", "sub/rep2.txt": "src-rep2"],
        dst: ["rep.txt": "dst-rep", "both.txt": "dst-both", "skip.txt": "dst-skip", "mine.txt": "m", "sub/rep2.txt": "dst-rep2", "sub/mine2.txt": "m2"])
    let srcBefore = snapshot(r.src), dstBefore = snapshot(r.dst)
    r.decisions = ["rep.txt": .replace, "both.txt": .keepBoth, "skip.txt": .skip, "rep2.txt": .replace]
    let result = r.run()
    check(result.complete == false && result.errors.isEmpty, "\(label): merge with replace, keep both and skip")
    let after = snapshot(r.dst)
    check(after["rep.txt"] == "src-rep" && after["sub/rep2.txt"] == "src-rep2", "\(label): replaced files are the new ones")
    check(after["both.txt"] == "dst-both" && after["copy of both.txt"] == "src-both", "\(label): keep both keeps both")
    check(after["skip.txt"] == "dst-skip" && after["mine.txt"] == "m" && after["sub/mine2.txt"] == "m2", "\(label): skipped and destination-only files untouched")
    if move {
        let s = snapshot(r.src)
        check(s == ["skip.txt": "src-skip"], "move: only the skipped file is left in the source")
    } else {
        check(snapshot(r.src) == srcBefore, "copy: source unchanged")
    }
    try r.undo()
    check(snapshot(r.dst) == dstBefore, "\(label): undo returns the destination to its state before the merge")
    check(snapshot(r.src) == srcBefore, "\(label): undo returns the source to its state before the merge")
}

// Folder against a file of the same name goes through the decision, not the merge.
do {
    let r = try Run("mixed", move: false, src: ["thing/in.txt": "I", "doc": "file"], dst: ["thing": "file", "doc/x.txt": "X"])
    r.decisions = ["thing": .skip, "doc": .skip]
    let result = r.run()
    check(Set(r.asked) == ["thing", "doc"] && !result.complete, "folder against file is asked, not merged")
    check(snapshot(r.dst) == ["thing": "file", "doc": "<dir>", "doc/x.txt": "X"], "folder against file: skip leaves the destination alone")
}

// Packages are one thing: two .app of the same name are asked, not merged.
do {
    let r = try Run("package", move: false,
                    src: ["Tool.app/Contents/new.txt": "N", "Tool.app/Contents/Info.plist": "new"],
                    dst: ["Tool.app/Contents/old.txt": "O", "Tool.app/Contents/Info.plist": "old"])
    check(FolderMerge.isMergeableFolder(r.src) && !FolderMerge.isMergeableFolder(r.src.appendingPathComponent("Tool.app")),
          "a .app is not a mergeable folder, a plain folder is")
    r.decisions = ["Tool.app": .skip]
    let result = r.run()
    check(r.asked == ["Tool.app"] && !result.complete, "package against package is asked like a file")
    check(snapshot(r.dst) == snapshot(r.dst) && !FileManager.default.fileExists(atPath: r.dst.appendingPathComponent("Tool.app/Contents/new.txt").path),
          "skipping a package does not mix its contents into the other")
}

// MOVE: Undo brings back the source folders the merge removed, empty ones and their properties too.
do {
    let r = try Run("emptied", move: true,
                    src: ["sub/a.txt": "A", "sub/hollow": "<dir>", "sub/deep/hollow2": "<dir>", "locked": "<dir>"],
                    dst: ["sub/hollow": "<dir>", "sub/deep/hollow2": "<dir>", "locked": "<dir>", "sub/b.txt": "B"])
    let srcBefore = snapshot(r.src)
    let old = Date(timeIntervalSince1970: 1_000_000_000)
    try fm.setAttributes([.posixPermissions: 0o750, .modificationDate: old], ofItemAtPath: r.src.appendingPathComponent("locked").path)
    try fm.setAttributes([.modificationDate: old], ofItemAtPath: r.src.appendingPathComponent("sub/hollow").path)
    let result = r.run()
    check(result.complete && !fm.fileExists(atPath: r.src.path), "emptied: the whole source is gone after the move")
    check(Set(r.emptied.map { $0.url.lastPathComponent }) == ["Folder", "sub", "hollow", "deep", "hollow2", "locked"],
          "emptied: every removed source folder is reported, the empty ones too")
    // Undo as the app does it: files back, then the folders.
    let made = FolderMerge.EmptiedFolder.prepare(r.emptied)
    try r.undo()
    FolderMerge.EmptiedFolder.finish(made)
    check(snapshot(r.src) == srcBefore, "emptied: undo brings back the empty subfolders")
    let locked = try fm.attributesOfItem(atPath: r.src.appendingPathComponent("locked").path)
    check((locked[.posixPermissions] as? NSNumber)?.intValue == 0o750 && locked[.modificationDate] as? Date == old, "emptied: undo gives a folder its permissions and date back")
    let hollow = try fm.attributesOfItem(atPath: r.src.appendingPathComponent("sub/hollow").path)
    check(hollow[.modificationDate] as? Date == old, "emptied: an empty subfolder gets its date back")
    // Redo: the folders go again where nothing is in them.
    try fm.createDirectory(at: r.src.appendingPathComponent("keep"), withIntermediateDirectories: true)
    try "x".write(to: r.src.appendingPathComponent("locked/x"), atomically: true, encoding: .utf8)
    FolderMerge.EmptiedFolder.remove(r.emptied)
    check(!fm.fileExists(atPath: r.src.appendingPathComponent("sub/hollow").path) && fm.fileExists(atPath: r.src.appendingPathComponent("sub/a.txt").path) && fm.fileExists(atPath: r.src.appendingPathComponent("locked/x").path),
          "emptied: redo removes emptied folders that are empty, not the ones that hold something")
}

// Undo leaves what now sits at an emptied folder's path alone: a file, a link, a folder the user made.
do {
    let r = try Run("emptied-occupied", move: true,
                    src: ["isfile": "<dir>", "islink": "<dir>", "isdir": "<dir>", "gone": "<dir>"],
                    dst: ["isfile": "<dir>", "islink": "<dir>", "isdir": "<dir>", "gone": "<dir>"])
    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: r.src.appendingPathComponent("gone").path)
    _ = r.run()
    let old = Date(timeIntervalSince1970: 1_000_000_000)
    let victim = r.src.deletingLastPathComponent().appendingPathComponent("victim")
    try fm.createDirectory(at: victim, withIntermediateDirectories: false)
    try fm.setAttributes([.posixPermissions: 0o755, .modificationDate: old], ofItemAtPath: victim.path)
    try fm.createDirectory(at: r.src, withIntermediateDirectories: true)
    try "f".write(to: r.src.appendingPathComponent("isfile"), atomically: true, encoding: .utf8)
    try fm.setAttributes([.posixPermissions: 0o644, .modificationDate: old], ofItemAtPath: r.src.appendingPathComponent("isfile").path)
    try fm.createSymbolicLink(at: r.src.appendingPathComponent("islink"), withDestinationURL: victim)
    try fm.createDirectory(at: r.src.appendingPathComponent("isdir"), withIntermediateDirectories: false)
    try fm.setAttributes([.posixPermissions: 0o711, .modificationDate: old], ofItemAtPath: r.src.appendingPathComponent("isdir").path)
    FolderMerge.EmptiedFolder.finish(FolderMerge.EmptiedFolder.prepare(r.emptied))
    let f = try fm.attributesOfItem(atPath: r.src.appendingPathComponent("isfile").path)
    check((f[.posixPermissions] as? NSNumber)?.intValue == 0o644 && f[.modificationDate] as? Date == old, "restore: a file at the path is not touched")
    let v = try fm.attributesOfItem(atPath: victim.path)
    check((v[.posixPermissions] as? NSNumber)?.intValue == 0o755 && v[.modificationDate] as? Date == old, "restore: the target of a link at the path is not touched")
    let d = try fm.attributesOfItem(atPath: r.src.appendingPathComponent("isdir").path)
    check((d[.posixPermissions] as? NSNumber)?.intValue == 0o711 && d[.modificationDate] as? Date == old, "restore: a folder already at the path keeps its properties")
    let g = try fm.attributesOfItem(atPath: r.src.appendingPathComponent("gone").path)
    check((g[.posixPermissions] as? NSNumber)?.intValue == 0o700, "restore: a missing folder is made with its properties")
    try? fm.removeItem(at: victim)
}

// Undo gives a folder back its properties after the files are back in it, as the app does it:
// make the folders, move the files, set the properties.
do {
    let base = root.appendingPathComponent("props")
    let old = Date(timeIntervalSince1970: 1_000_000_000)
    for rel in ["priv", "ro/sub", "dated"] { try fm.createDirectory(at: base.appendingPathComponent(rel), withIntermediateDirectories: true) }
    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: base.appendingPathComponent("priv").path)
    try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: base.appendingPathComponent("ro").path)
    try fm.setAttributes([.modificationDate: old], ofItemAtPath: base.appendingPathComponent("dated").path)
    let folders = ["priv", "ro", "ro/sub", "dated"].compactMap { FolderMerge.EmptiedFolder(base.appendingPathComponent($0)) }
    check(folders.count == 4, "properties: the folders were read")
    // The merge took them away.
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: base.appendingPathComponent("ro").path)
    try fm.removeItem(at: base)
    try fm.createDirectory(at: base, withIntermediateDirectories: true)
    let made = FolderMerge.EmptiedFolder.prepare(folders)
    check(made.count == 4, "properties: every missing folder is made")
    func mode(_ rel: String) -> Int? { ((try? fm.attributesOfItem(atPath: base.appendingPathComponent(rel).path))?[.posixPermissions] as? NSNumber)?.intValue }
    check(mode("priv") == 0o700 && mode("ro") == 0o700 && mode("dated") == 0o700, "properties: folders are private while the files come back")
    for rel in ["priv/a.txt", "ro/b.txt", "ro/sub/c.txt", "dated/d.txt"] {
        try "x".write(to: base.appendingPathComponent(rel), atomically: true, encoding: .utf8)
    }
    FolderMerge.EmptiedFolder.finish(made)
    check(mode("priv") == 0o700, "properties: a 0700 folder with a file is not left readable")
    check(mode("ro") == 0o555 && mode("ro/sub") == 0o755, "properties: a 0555 folder with a file and a subfolder, and the subfolder")
    let dated = try fm.attributesOfItem(atPath: base.appendingPathComponent("dated").path)
    check(dated[.modificationDate] as? Date == old, "properties: the date of a folder with a file is back")
    check(fm.fileExists(atPath: base.appendingPathComponent("ro/sub/c.txt").path), "properties: the files are there")
    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: base.appendingPathComponent("ro").path)
}

// A copy reports no emptied folders.
do {
    let r = try Run("emptied-copy", move: false, src: ["sub/a.txt": "A", "hollow": "<dir>"], dst: ["hollow": "<dir>"])
    _ = r.run()
    check(r.emptied.isEmpty, "a copy removes no source folder")
}

// A subfolder that is on both sides and cannot be read in the source is an error, not an empty folder (#47).
for move in [false, true] {
    let r = try Run("unreadable-\(move)", move: move, src: ["ok.txt": "O", "locked/secret.txt": "S"], dst: ["locked/other.txt": "T"])
    let locked = r.src.appendingPathComponent("locked").path
    try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked)
    let result = r.run()
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked)
    check(!result.complete && result.errors.count == 1, "unreadable subfolder (\(move ? "move" : "copy")): reported")
    check(snapshot(r.src)["locked/secret.txt"] == "S", "unreadable subfolder (\(move ? "move" : "copy")): its content stays in the source")
    check(snapshot(r.dst)["ok.txt"] == "O", "unreadable subfolder (\(move ? "move" : "copy")): the rest arrives")
}

// Names that differ only in case, or in the way an accent is written, on a disk that takes them for one (#118).
// The disk is made up: `list`, `exists` and `same` answer for it.
for move in [true, false] {
    func merge(src: [String], dst: [String], caseSensitive: Bool, folders: Set<String> = [], keepBoth: String? = nil) -> (put: [String], left: [String], result: FolderMerge.Result, there: [String], walked: Int) {
        func key(_ name: String) -> String { caseSensitive ? name.utf8.map(String.init).joined(separator: ".") : name.precomposedStringWithCanonicalMapping.lowercased() }
        var there = dst, put: [String] = [], left: [String] = [], walked = 0
        let a = URL(fileURLWithPath: "/made-up/src"), b = URL(fileURLWithPath: "/made-up/dst")
        var hooks = FolderMerge.Hooks(
            isCancelled: { false }, isMergeable: { folders.contains($0.lastPathComponent) },
            decide: { s, _ in s.lastPathComponent == keepBoth ? .keepBoth : .replace },
            transfer: { s, d in put.append(s.lastPathComponent); there.append(d.lastPathComponent) },
            replace: { s, d in put.append(s.lastPathComponent); there.removeAll { key($0) == key(d.lastPathComponent) }; there.append(d.lastPathComponent) },
            unique: { _ in b.appendingPathComponent("b.txt") }, same: { _, _ in false }, placed: { _, _ in }, left: { left.append($0.lastPathComponent) })
        hooks.list = { folder in
            if folder == a { return src }
            if folder == b { return there }
            if folder.path.hasPrefix(a.path) { walked += 1 }
            return []
        }
        hooks.exists = { url in there.contains { key($0) == key(url.lastPathComponent) } }
        hooks.removeEmpty = { _ in }
        let result = FolderMerge.merge(a, into: b, move: move, hooks: hooks)
        return (put, left, result, there, walked)
    }
    let how = move ? "move" : "copy"
    var r = merge(src: ["Report.txt", "report.txt", "z.txt"], dst: [], caseSensitive: false)
    check(r.put == ["Report.txt", "z.txt"] && r.left == ["report.txt"] && r.result.errors.count == 1 && !r.result.complete,
          "case clash (\(how)): the second one stays and is reported, although the rule is Replace (\(r.put))")
    r = merge(src: ["Report.txt", "report.txt"], dst: ["REPORT.TXT"], caseSensitive: false)
    check(r.put == ["Report.txt"] && r.left == ["report.txt"], "case clash (\(how)): also after the first one replaced an older item")
    r = merge(src: ["report.txt"], dst: ["Report.txt"], caseSensitive: false)
    check(r.put == ["report.txt"] && r.result.errors.isEmpty, "case clash (\(how)): an older item in other case is an ordinary conflict")
    r = merge(src: ["Report.txt", "report.txt"], dst: ["report.txt"], caseSensitive: true)
    check(r.put == ["Report.txt", "report.txt"] && r.result.errors.isEmpty, "case clash (\(how)): a disk that tells them apart gets both")
    r = merge(src: ["\u{e9}.txt", "e\u{301}.txt"], dst: [], caseSensitive: false)
    check(r.put.count == 1 && r.left.count == 1, "case clash (\(how)): two spellings of one accent")
    // Keep Both gave a.txt the name b.txt a moment ago, and the source has a b.txt of its own.
    r = merge(src: ["a.txt", "b.txt"], dst: ["a.txt"], caseSensitive: true, keepBoth: "a.txt")
    check(r.put == ["a.txt"] && r.left == ["b.txt"], "case clash (\(how)): a name made by Keep Both is not replaced by the next item (\(r.put))")
    r = merge(src: ["Docs", "docs"], dst: ["DOCS"], caseSensitive: false, folders: ["Docs", "docs"])
    check(r.walked == 1 && r.left == ["docs"], "case clash (\(how)): two folders are not merged into one")
}

exit(failures == 0 ? 0 : 1)
