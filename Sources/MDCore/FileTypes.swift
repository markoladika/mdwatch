import Foundation

// REQ-109 — accepted Markdown extensions, declared ONCE.
//
// Previously duplicated in main.swift:285 (open panel) and main.swift:348 (drag-drop),
// which is exactly the kind of drift REQ-702 exists to remove.

public enum FileTypes {
    /// Extensions MDWatch will open. Lowercase, no leading dot.
    public static let markdown: [String] = ["md", "markdown", "mdown", "mkd", "txt"]

    public static func isSupported(_ url: URL) -> Bool {
        markdown.contains(url.pathExtension.lowercased())
    }

    public static func filter(_ urls: [URL]) -> [URL] {
        urls.filter(isSupported)
    }
}
