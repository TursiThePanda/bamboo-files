import Foundation
import UniformTypeIdentifiers

// Run with scripts/test.sh. Compiled together with app/Sources/PictureOpener.swift only.

nonisolated(unsafe) var failures = 0   // the tests run on one thread
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    if ok { print("ok   \(what)") } else { failures += 1; print("FAIL \(what) (line \(line))") }
}
func type(_ name: String) -> UTType? { PictureOpener.pictureType(URL(fileURLWithPath: "/x/" + name)) }

let jpeg = Set([UTType.jpeg.identifier])

check(type("a.JPG") == .jpeg && type("a.jpeg") == .jpeg, "jpg and jpeg are one type")
check(type("a.pdf") == nil && type("a.txt") == nil && type("a") == nil, "not pictures")

check(PictureOpener.of(.jpeg, choice: "bamboo", ownApp: []) == .viewer, "the viewer by default")
check(PictureOpener.of(.jpeg, choice: "bamboo", ownApp: jpeg) == .systemDefault, "Get Info wins over the viewer")
check(PictureOpener.of(.png, choice: "bamboo", ownApp: jpeg) == .viewer, "other types stay in the viewer")
check(PictureOpener.of(.png, choice: "system", ownApp: []) == .systemDefault, "default app")
check(PictureOpener.of(.png, choice: "/Applications/A.app", ownApp: jpeg) == .app("/Applications/A.app"), "chosen app")
check(PictureOpener.of(.jpeg, choice: "/Applications/A.app", ownApp: jpeg) == .systemDefault, "Get Info wins over a chosen app")

if failures > 0 { print("\(failures) failed"); exit(1) }
print("picture opener tests passed")
