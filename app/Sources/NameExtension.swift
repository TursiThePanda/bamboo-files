import Foundation

/// Which part of a file name is its extension, and whether a rename lost or changed it. Pure, so
/// the rule is tested alone; the question itself is asked in FileQueue.rename.
enum NameExtension {
    /// What a rename of a file amounts to.
    enum Verdict: Equatable {
        /// Nothing to ask.
        case fine
        /// The extension was removed or changed. `keeping` is the new name with the old extension.
        case ask(oldExtension: String, newExtension: String?, keeping: String)
    }

    /// Endings that make a compound extension with ".tar".
    private static let compressors: Set<String> = ["gz", "bz2", "xz", "zst", "lz", "lzma", "z", "br"]

    /// The extension without its dot ("zip", "tar.gz"), or nil. A leading dot is a hidden file, not
    /// an extension (".zshrc"); an extension has letters or digits only and no space, so "Verze 2.0
    /// final" and "v1.2.3" have none; digits alone count from three on (".001" of a split archive).
    static func of(_ name: String) -> String? {
        guard let (stem, ext) = split(name) else { return nil }
        if compressors.contains(ext.lowercased()), let inner = split(stem), inner.ext.lowercased() == "tar" {
            return inner.ext + "." + ext
        }
        return ext
    }

    /// The name without its extension.
    static func stem(_ name: String) -> String {
        guard let ext = of(name) else { return name }
        return String(name.dropLast(ext.count + 1))
    }

    /// `isFolder` is for folders; a package (.app) is a file. Names are compared as typed, without
    /// the surrounding white space the rename trims anyway.
    static func check(old: String, new: String, isFolder: Bool) -> Verdict {
        guard !isFolder, new != old, let oldExt = of(old) else { return .fine }
        let newExt = of(new)
        if let newExt, newExt.lowercased() == oldExt.lowercased() { return .fine }
        var base = stem(new)
        while base.hasSuffix(".") { base.removeLast() }
        return .ask(oldExtension: oldExt, newExtension: newExt, keeping: base + "." + oldExt)
    }

    private static func split(_ name: String) -> (stem: String, ext: String)? {
        guard let dot = name.lastIndex(of: ".") else { return nil }
        let stem = String(name[..<dot])
        let ext = String(name[name.index(after: dot)...])
        guard !stem.isEmpty, !ext.isEmpty, ext.count <= 12,
              ext.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        if ext.allSatisfy(\.isNumber), ext.count < 3 { return nil }
        return (stem, ext)
    }
}
