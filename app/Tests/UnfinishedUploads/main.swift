import Foundation

// Run with scripts/test.sh. Hidden names of uploads to a server, and what a crash left of them (#117).
// Once against a server in memory that can misbehave, once against macOS's own sftp-server on a pipe.

nonisolated(unsafe) var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}
nonisolated(unsafe) let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent("unfinished-uploads-\(UUID().uuidString)")
let notes = root.appendingPathComponent("notes")
try fm.createDirectory(at: root, withIntermediateDirectories: true)
func noteNames() -> [String] { (try? fm.contentsOfDirectory(atPath: notes.path)) ?? [] }
func url(_ path: String, _ server: String = "test") -> URL { URL(string: "sftp://\(server)")!.appendingPathComponent(path) }

/// Files and folders by path. A rename replaces what is there, as many FTP servers do it.
final class Memory: RemoteClient, @unchecked Sendable {
    var items: [String: String?] = [:]   // nil: a folder
    var calls: [String] = []
    var down = false, noRename = false, noFolderRename = false, noDots = false, noDelete = false
    /// The next renames work, but the answer does not arrive.
    var lostAnswers = 0
    var beforeRename: (() -> Void)?

    private func ask(_ call: String) throws {
        if down { throw RemoteError.connection("down") }
        calls.append(call)
    }
    private func refuse(_ path: String) throws {
        if noDots, (path as NSString).lastPathComponent.hasPrefix(".") { throw RemoteError.status(3, "") }
    }
    func list(_ path: String) throws -> [RemoteEntry] { try ask("list"); return [] }
    func stat(_ path: String) throws -> RemoteAttributes {
        try ask("stat \(path)")
        guard let item = items[path] else { throw RemoteError.status(2, "") }
        return RemoteAttributes(size: item.map { UInt64($0.utf8.count) }, permissions: item == nil ? 0o040755 : 0o100644)
    }
    func makeDirectory(_ path: String) throws { try ask("mkdir \(path)"); try refuse(path); items[path] = .some(nil) }
    func createEmptyFile(_ path: String) throws { try ask("create \(path)"); try refuse(path); items[path] = "" }
    func removeRecursively(_ path: String) throws {
        try ask("remove \(path)")
        if noDelete { throw RemoteError.status(3, "") }
        guard items[path] != nil else { throw RemoteError.status(2, "") }
        items = items.filter { $0.key != path && !$0.key.hasPrefix(path + "/") }
    }
    func removeEmptyDirectory(_ path: String) throws { try removeRecursively(path) }
    func rename(_ from: String, to: String) throws {
        try ask("rename \(from) \(to)")
        beforeRename?()
        guard let item = items[from] else { throw RemoteError.status(2, "") }
        if noRename || noFolderRename && item == nil { throw RemoteError.status(3, "") }
        for (path, value) in items where path == from || path.hasPrefix(from + "/") {
            items[path] = nil
            items[to + path.dropFirst(from.count)] = value
        }
        if lostAnswers > 0 { lostAnswers -= 1; throw RemoteError.connection("lost") }
    }
    func setPermissions(_ path: String, _ mode: UInt32) throws {}
    func download(_ remote: String, to local: URL, progress: (Int64) -> Bool) throws {}
    func upload(_ local: URL, to remote: String, mode: UInt32, progress: (Int64) -> Bool) throws {}
    var hasPermissions: Bool { false }
    var hidden: [String] { items.keys.filter { $0.contains("/.") }.sorted() }
}
func job(_ server: Memory) -> UnfinishedUploads { UnfinishedUploads(notes: notes, connect: { _ in server }) }
func message(_ work: () throws -> Void) -> Error? { do { try work(); return nil } catch { return error } }

// The ordinary way.
do {
    let server = Memory(), uploads = job(server)
    let target = url("/a/Zpráva č. 1 #2.txt")
    let part = uploads.name(beside: target)
    check(part.path.hasPrefix("/a/.bamboo-part-") && part != uploads.name(beside: target), "every name is new, hidden and beside the target")
    check(noteNames().count == 1, "it is noted before anything is sent")
    server.items[part.path] = "whole"
    try uploads.rename(part, to: target)
    check(server.items == ["/a/Zpráva č. 1 #2.txt": "whole"], "a whole upload gets its name")
}
try? fm.removeItem(at: notes)
do {
    let server = Memory(), uploads = job(server), part = uploads.name(beside: url("/a/x"))
    server.items[part.path] = "1"
    try uploads.rename(part, to: url("/a/x"))
    uploads.finished()
    check(noteNames().isEmpty && UnfinishedUploads.take(for: url("/")).isEmpty, "the note goes with the last hidden name")
}

// The rename.
do {
    let server = Memory(), uploads = job(server), part = uploads.name(beside: url("/a/x"))
    server.items = [part.path: "new", "/a/x": "someone else's"]
    let error = message { try uploads.rename(part, to: url("/a/x")) }
    check(error is UnfinishedCopies.NameTaken && server.items["/a/x"] == "someone else's", "an item that appeared meanwhile is never renamed over, also where the server would do it")
    check(uploads.remove(part) && server.hidden.isEmpty && noteNames().isEmpty, "the upload can then be taken away")
}
do {
    let server = Memory(), uploads = job(server), part = uploads.name(beside: url("/a/x"))
    server.items[part.path] = "new"; server.lostAnswers = 1
    check(message { try uploads.rename(part, to: url("/a/x")) } == nil && server.items == ["/a/x": "new"] && noteNames().isEmpty, "a rename whose answer was lost counts as done")
}
do {
    let server = Memory(), uploads = job(server), part = uploads.name(beside: url("/a/x"))
    server.items[part.path] = "new"; server.noRename = true
    check(message { try uploads.rename(part, to: url("/a/x")) } != nil && server.items == [part.path: "new"] && noteNames().count == 1, "a refused rename is an error, and the name stays noted")
    _ = uploads.remove(part)
}

// Servers on which a hidden name does not work.
do {
    let server = Memory(), uploads = job(server)
    check(try uploads.canRename(beside: url("/a/x", "good"), isFolder: false) && server.items.isEmpty && noteNames().isEmpty, "a server that renames: nothing is left of the try")
    let asked = server.calls.count
    check(try uploads.canRename(beside: url("/a/deep/er/x", "good"), isFolder: false) && server.calls.count == asked, "the answer holds for the folders inside, without asking")
    _ = try uploads.canRename(beside: url("/b/x", "good"), isFolder: false)
    check(server.calls.count > asked, "not for a folder beside it")
}
do {
    let server = Memory(), uploads = job(server)
    server.noRename = true
    check(try !uploads.canRename(beside: url("/in/x", "drop"), isFolder: false) && server.items.isEmpty && noteNames().isEmpty, "uploads but no renames: straight to the name, as before")
    let asked = server.calls.count
    check(try !uploads.canRename(beside: url("/in/y", "drop"), isFolder: false) && server.calls.count == asked, "asked once only")
}
do {
    let server = Memory(), uploads = job(server)
    server.noFolderRename = true
    check(try uploads.canRename(beside: url("/a/x", "files"), isFolder: false) && !uploads.canRename(beside: url("/a/x", "files"), isFolder: true), "a server that renames files only")
}
do {
    let server = Memory(), uploads = job(server)
    server.noRename = true; server.noDelete = true
    check(try !uploads.canRename(beside: url("/in/x", "box"), isFolder: false) && uploads.takeTryLeft() != nil && server.items.count == 1, "a folder that only takes uploads: the empty item that stays is told")
    check(noteNames() == ["Upload Only"], "it is not tried to remove it again and again")
    UnfinishedUploads.forgetForTest()   // the next start of the app
    check(try !job(server).canRename(beside: url("/in/y", "box"), isFolder: false) && server.items.count == 1 && uploads.takeTryLeft() == nil, "the next start puts no second one there")
}
try? fm.removeItem(at: notes)
do {
    let server = Memory(), uploads = job(server)
    _ = try uploads.canRename(beside: url("/a/x", "strict"), isFolder: false)
    let target = url("/a/in/x", "strict"), part = uploads.name(beside: target)
    server.items[part.path] = "new"; server.noRename = true
    check(try uploads.canRename(beside: target, isFolder: false) && message { try uploads.rename(part, to: target) } != nil && uploads.remove(part), "a folder inside that is stricter: the first upload fails")
    check(try !uploads.canRename(beside: target, isFolder: false) && uploads.canRename(beside: url("/a/y", "strict"), isFolder: false), "the next one goes straight to its name, only there")
}
do {
    let server = Memory(), uploads = job(server)
    server.noDots = true
    check(try !uploads.canRename(beside: url("/a/x", "dots"), isFolder: false) && noteNames().isEmpty, "a server that refuses names with a dot in front")
    server.down = true
    check(message { _ = try uploads.canRename(beside: url("/c/x", "dots"), isFolder: false) } != nil, "no connection is an error, not an answer")
}
try? fm.removeItem(at: notes)
_ = UnfinishedUploads.take(for: url("/", "dots"))

// A server that stopped answering: said, noted, and cleaned at the next chance.
do {
    let server = Memory(), uploads = job(server), part = uploads.name(beside: url("/a/film.mov"))
    server.items = [part.path: "half", "/a/film.mov": "older", "/a/.bamboo-part-mine": "not ours"]
    server.down = true
    check(!uploads.remove(part), "what cannot be removed is reported")
    uploads.finished()
    check(noteNames().count == 1, "and stays noted")
    server.down = false
    check(UnfinishedUploads.take(for: url("/", "other")).isEmpty, "another server is not asked")
    let left = UnfinishedUploads.take(for: url("/somewhere"))
    check(left.count == 1 && UnfinishedUploads.take(for: url("/")).isEmpty, "the note is handed out once")
    UnfinishedUploads.clean(left, on: server)
    check(server.items == ["/a/film.mov": "older", "/a/.bamboo-part-mine": "not ours"] && noteNames().isEmpty, "the half upload goes, nothing else does")
}

// A crash in the middle of a Replace.
do {
    let server = Memory()
    let (one, two) = (job(server), job(server))
    let gone = one.aside(for: url("/a/gone")), done = two.aside(for: url("/a/done"))
    server.items = [gone.path: "old", done.path: "old", "/a/done": "new"]
    let left = noteNames().map { notes.appendingPathComponent($0) }
    server.down = true
    UnfinishedUploads.clean(left, on: server)
    check(noteNames().count == 2 && server.items.count == 3, "without an answer nothing changes")
    server.down = false
    UnfinishedUploads.clean(left, on: server)
    check(server.items == ["/a/gone": "old", "/a/done": "new"] && noteNames().isEmpty, "an old item whose place is empty comes back, one that was replaced goes")
}
do {
    let server = Memory()
    server.items = ["/a/important": "x"]
    try fm.createDirectory(at: notes, withIntermediateDirectories: true)
    let note = notes.appendingPathComponent("1-abcdefgh")
    try JSONEncoder().encode([UnfinishedUploads.Entry(hidden: url("/a/important").absoluteString)]).write(to: note)
    UnfinishedUploads.clean([note], on: server)
    check(server.items.count == 1, "a note never makes Bamboo remove a name that is not its own")
}

// The real thing: macOS's sftp-server.
do {
    let script = root.appendingPathComponent("ssh"), disk = root.appendingPathComponent("disk")
    try "#!/bin/sh\nexec /usr/libexec/sftp-server\n".write(to: script, atomically: true, encoding: .utf8)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    try fm.createDirectory(at: disk, withIntermediateDirectories: true)
    let client = try SFTPClient(target: RemoteTarget(URL(string: "sftp://pipe/")!)!, serverID: nil, program: script.path)
    defer { client.close() }
    let uploads = UnfinishedUploads(notes: notes, connect: { _ in client })
    let local = root.appendingPathComponent("local"), target = url(disk.path + "/é film.mov", "pipe")
    let data = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0) })
    try data.write(to: local)
    func here() -> [String] { ((try? fm.contentsOfDirectory(atPath: disk.path)) ?? []).sorted() }
    check(try uploads.canRename(beside: target, isFolder: false) && uploads.canRename(beside: target, isFolder: true) && here().isEmpty, "sftp-server: renames files and folders, nothing is left")
    let part = uploads.name(beside: target)
    try client.upload(local, to: part.path) { _ in true }
    check(here().count == 1 && here()[0].hasPrefix(".bamboo-part-"), "sftp-server: nothing under the final name while it is sent")
    try uploads.rename(part, to: target)
    check(try here().count == 1 && Data(contentsOf: URL(fileURLWithPath: target.path)) == data, "sftp-server: then the whole file has it")
    let second = uploads.name(beside: target)
    try client.upload(local, to: second.path) { _ in false }
    check(message { try uploads.rename(second, to: target) } is UnfinishedCopies.NameTaken, "sftp-server: a name that is taken is told as such")
    check(uploads.remove(second) && here().count == 1 && noteNames().filter { !$0.hasPrefix("1-") }.isEmpty, "sftp-server: a stopped upload is removed")
}

try? fm.removeItem(at: root)
print(failures == 0 ? "all ok" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
