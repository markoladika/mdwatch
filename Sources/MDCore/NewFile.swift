import Foundation

// REQ-112 — make a new note from inside the app.
//
// The rule: a container is a list of paths, so a new file must exist on disk before it
// can be tracked. The name the user types is not a path — it is turned into one here,
// safely, and never allowed to escape the notes folder.

public enum NewFile {

    public enum Failure: Error, Equatable {
        case emptyName
        case unsafeName        // tried to escape the folder
        case alreadyExists(URL)
        case couldNotCreate(String)
    }

    /// Turns a typed title into a file name. Keeps it readable rather than slugging it
    /// to death — `Sprint plan.md`, not `sprint-plan.md` — because the name is what the
    /// user will scan for in the sidebar.
    public static func fileName(from title: String) -> String? {
        var name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }

        // `/` and `:` are the only characters that can turn a name into a path on macOS.
        name = name.replacingOccurrences(of: "/", with: "-")
                   .replacingOccurrences(of: ":", with: "-")

        // Collapse the debris that leaves behind. Without this, "../../etc/passwd"
        // becomes "-..-etc-passwd.md" — safe, but nobody wants that in their sidebar.
        while name.contains("--") { name = name.replacingOccurrences(of: "--", with: "-") }
        while name.contains("..") { name = name.replacingOccurrences(of: "..", with: ".") }
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: "-. "))

        guard !name.isEmpty else { return nil }
        if !FileTypes.isSupported(URL.file(name)) { name += ".md" }
        return name
    }

    /// `Untitled.md`, or the first `Untitled N.md` that is free.
    public static func untitled(in folder: URL, exists: (URL) -> Bool) -> URL {
        var candidate = folder.appendingPathComponent("Untitled.md")
        var n = 2
        while exists(candidate) {
            candidate = folder.appendingPathComponent("Untitled \(n).md")
            n += 1
        }
        return candidate
    }

    public static func isUntitled(_ url: URL) -> Bool {
        url.lastPathComponent.range(of: #"^Untitled( \d+)?\.md$"#, options: .regularExpression) != nil
    }

    /// The name a still-untitled file should be offered, from its first heading.
    /// Nil when there is no heading yet or the file already has a name of its own.
    public static func suggestedName(for url: URL, text: String) -> String? {
        guard isUntitled(url) else { return nil }
        for line in text.split(separator: "\n", omittingEmptySubsequences: true).prefix(5) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("#") else { continue }
            let title = trimmed.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
            guard let name = fileName(from: title), !isUntitled(URL.file(name)) else { return nil }
            return name
        }
        return nil
    }

    /// A first line, so the file is never a blank page.
    public static func body(for fileName: String) -> String {
        let title = (fileName as NSString).deletingPathExtension
        return "# \(title)\n\n"
    }

    /// Where the file will be written, or a failure explaining why it will not be.
    public static func destination(title: String, in folder: URL,
                                   exists: (URL) -> Bool) -> Result<URL, Failure> {
        guard let name = fileName(from: title) else { return .failure(.emptyName) }

        let url = folder.appendingPathComponent(name).standardizedFileURL
        // Belt and braces: after standardizing, it must still be inside the folder.
        let root = folder.standardizedFileURL.path
        guard url.path.hasPrefix(root.hasSuffix("/") ? root : root + "/") else {
            return .failure(.unsafeName)
        }
        guard !exists(url) else { return .failure(.alreadyExists(url)) }
        return .success(url)
    }
}
