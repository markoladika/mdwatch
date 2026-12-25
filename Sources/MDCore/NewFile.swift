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
        if !FileTypes.isSupported(URL(fileURLWithPath: name)) { name += ".md" }
        return name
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
