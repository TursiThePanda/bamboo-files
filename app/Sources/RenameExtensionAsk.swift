import AppKit

/// The question when a rename would drop or change a file's extension, as in Finder. The rule is
/// NameExtension; this shows it. Only one is open at a time: a field that ends twice (a click
/// elsewhere and a window switch) must not stack a second dialog on the first.
@MainActor
enum RenameExtensionAsk {
    private static var isOpen = false

    /// The name to rename to, or nil when the person cancelled (or a question is already open).
    static func resolve(old: String, new: String, isFolder: Bool) -> String? {
        guard case .ask(let oldExt, let newExt, let keeping) = NameExtension.check(old: old, new: new, isFolder: isFolder) else { return new }
        guard !isOpen else { return nil }
        isOpen = true
        defer { isOpen = false }
        let alert = NSAlert()
        alert.messageText = String(localized: "Keep the extension “.\(oldExt)”?", comment: "%@ is a file extension without its dot")
        alert.informativeText = newExt == nil
            ? String(localized: "The new name “\(new)” has no extension. Without it the file may not open in the right app.", comment: "%@ is a file name")
            : String(localized: "The new name “\(new)” has a different extension. The file may no longer open in the right app.", comment: "%@ is a file name")
        alert.addButton(withTitle: String(localized: "Keep “.\(oldExt)”", comment: "Button; %@ is a file extension without its dot"))
        alert.addButton(withTitle: newExt.map { String(localized: "Use “.\($0)”", comment: "Button; %@ is a file extension without its dot") }
            ?? String(localized: "Remove “.\(oldExt)”", comment: "Button; %@ is a file extension without its dot"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.assignKeys(returnButton: 0, cancel: 2)
        switch alert.runModal() {
        case .alertFirstButtonReturn: return keeping
        case .alertSecondButtonReturn: return new
        default: return nil
        }
    }
}
