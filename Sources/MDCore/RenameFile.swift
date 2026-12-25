import Foundation

// REQ-116 — rename a file from the sidebar.
//
// This is the one place MDWatch moves something on disk. Everything else adds a path to
// a list or writes to a file the user opened. So the rules are strict: the new name must
// stay in the same folder, must not collide, and the container's stored path must follow
// the file — a rename that leaves a dangling path is worse than no rename at all.

public enum RenameFile {

    public enum Failure: Error, Equatable {
        case emptyName
        case unchanged
        case alreadyExists(URL)
    }

    /// Where the renamed file will live, or why it will not move.
    ///
    /// Keeps the original extension when the user does not type one, so clearing the
    /// name back to "STATUS" does not silently turn `STATUS.md` into an extensionless file.
    public static func destination(for url: URL, newName: String,
                                   exists: (URL) -> Bool) -> Result<URL, Failure> {
        var name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return .failure(.emptyName) }

        name = name.replacingOccurrences(of: "/", with: "-")
                   .replacingOccurrences(of: ":", with: "-")
        while name.contains("--") { name = name.replacingOccurrences(of: "--", with: "-") }
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: "-. "))
        guard !name.isEmpty else { return .failure(.emptyName) }

        if (name as NSString).pathExtension.isEmpty {
            let original = url.pathExtension
            name += original.isEmpty ? ".md" : ".\(original)"
        }

        guard name != url.lastPathComponent else { return .failure(.unchanged) }

        let destination = url.deletingLastPathComponent().appendingPathComponent(name)
        guard !exists(destination) else { return .failure(.alreadyExists(destination)) }
        return .success(destination)
    }

    /// What the sidebar should show while editing: the name without its extension, so
    /// the user edits the title rather than fighting `.md` on every rename.
    public static func editableTitle(for url: URL) -> String {
        let base = url.deletingPathExtension().lastPathComponent
        return base.isEmpty ? url.lastPathComponent : base
    }
}
