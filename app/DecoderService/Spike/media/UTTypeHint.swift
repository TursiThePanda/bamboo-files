import Foundation
import UniformTypeIdentifiers

/// The UTI the app passes as a hint, as FileDetails takes it from the file's content type.
enum UTTypeHint {
    static func of(_ url: URL) -> String {
        (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType?.identifier ?? "public.mpeg-4"
    }
}
