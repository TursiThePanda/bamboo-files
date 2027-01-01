import AppKit
import Combine
import Security

enum Alerts {
    @MainActor
    static func error(_ title: String, _ error: Error? = nil, detail: String? = nil) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = detail ?? error?.localizedDescription ?? ""
        alert.runModal()
    }

    /// A question with two answers; true for the first button.
    @MainActor
    static func confirm(_ title: String, detail: String, button: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: String(localized: "Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Asks for one line of text; nil when cancelled.
    @MainActor
    static func ask(_ title: String, value: String, button: String = String(localized: "OK")) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: String(localized: "Cancel"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = value
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let text = field.stringValue.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}

/// Command-line tools run to the end. Blocks until the tool exits, so call it off the main
/// thread. JobWorker.runTool is the one runner kept apart: it stops a tool when its job is cancelled.
enum Tool {
    /// Exit status -1 means the tool did not start. `output` is stdout, with stderr too unless
    /// `errors` is false. stdin is empty, so a tool that asks for input gives up.
    @discardableResult
    nonisolated static func run(_ path: String, _ arguments: [String], errors: Bool = true) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = errors ? pipe : FileHandle.nullDevice
        guard (try? process.run()) != nil else { return (-1, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}

/// One generic password item in the login Keychain. Writing updates the item in place, so a
/// failed write never loses what was there.
enum KeychainItem {
    private static func query(_ service: String, _ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func read(service: String, account: String) -> Data? { reading(service: service, account: account).data }

    /// `read` that tells an item that is not there from a Keychain that refused.
    static func reading(service: String, account: String) -> KeychainReading {
        var q = query(service, account)
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        return KeychainReading(status: status, data: out as? Data)
    }

    static func delete(service: String, account: String) {
        SecItemDelete(query(service, account) as CFDictionary)
    }

    static func store(_ data: Data, service: String, account: String, label: String) -> OSStatus {
        let query = query(service, account)
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecAttrLabel as String] = label
            add[kSecValueData as String] = data
            status = SecItemAdd(add as CFDictionary, nil)
        }
        if status != errSecSuccess { NSLog("Bamboo: Keychain write for \(service) failed: \(status)") }
        return status
    }
}

/// Runs blocking work (disk, decoding, parsing) on a background thread. Awaiting a bare
/// `Task.detached { }.value` does not pass cancellation on, so cancelled work ran to the end and
/// its result still reached the caller; here cancelling the caller cancels the work too. Work
/// that has not started is skipped; long work can check `Task.isCancelled`. Callers should still
/// check `Task.isCancelled` (or that the result is for what is shown now) before using it.
func offMain<T: Sendable>(priority: TaskPriority = .userInitiated, _ work: @escaping @Sendable () throws -> T) async throws -> T {
    let task = Task.detached(priority: priority) { () throws -> T in
        try Task.checkCancellation()
        return try work()
    }
    return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
}
