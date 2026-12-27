import Foundation

// REQ-109 — accepted Markdown extensions, declared ONCE.
//
// Previously duplicated in main.swift:285 (open panel) and main.swift:348 (drag-drop),
// which is exactly the kind of drift REQ-702 exists to remove.

/// REQ-1761 — where a path lives, decided from the path alone.
///
/// Pure arithmetic on purpose: the sidebar needs this while drawing, and it must hold
/// for a volume that is currently unreachable — a disconnected drive is still a drive,
/// not a deleted file. Anything requiring the filesystem lives in `MDPlatform`.
public enum VolumePath {
    /// `/Volumes/dev/a/b.md` -> `/Volumes/dev`. Nil for paths outside `/Volumes`.
    public static func root(for url: URL) -> String? {
        let parts = url.pathComponents
        // A mounted drive, or a machine reached over ssh (`/ssh/<host>`, Locations.swift).
        guard parts.count >= 3, parts[1] == "Volumes" || parts[1] == "ssh" else { return nil }
        return "/" + parts[1] + "/" + parts[2]
    }

    public static func isOnAVolume(_ url: URL) -> Bool { root(for: url) != nil }
}

/// REQ-1780 — folders macOS gates behind a TCC permission prompt.
///
/// The prompt fires on **programmatic** access. A file the user picked in an open panel,
/// or dragged in, is already granted and never prompts — which is why other editors seem
/// to ask nothing: they open what you chose, they do not scan your Downloads on launch.
///
/// MDWatch's background sweep did scan them, so a single tracked file in `~/Downloads`
/// was enough to raise a prompt every launch. Ad-hoc signing then meant the answer never
/// stuck, because every build changes the signature TCC identifies the app by.
public enum ProtectedFolders {

    static let names = ["Documents", "Downloads", "Desktop"]

    /// True when touching this path programmatically could raise a TCC prompt.
    ///
    /// Takes `home` rather than asking the system: `MDCore` must not (REQ-704).
    public static func isGated(_ url: URL, home: URL) -> Bool {
        // Plain text comparison: tracked paths are absolute, and asking the system to
        // standardise one makes it look at the disk — on the main thread, per file.
        let root = home.path
        let path = URL.lexicallyNormalized(url.path)      // so `dev/../Downloads` cannot sneak past
        return names.contains { path.hasPrefix("\(root)/\($0)/") }
    }
}

public extension URL {
    /// A file URL built WITHOUT asking the disk.
    ///
    /// `URL(fileURLWithPath:)` stats the path to learn whether it is a directory. Doing
    /// that for every tracked file on a network share took six seconds of main thread at
    /// launch (measured 2026-12-25). Everything that turns a stored path into a URL uses
    /// this instead; `check-boundaries.sh` refuses the other form.
    static func file(_ path: String) -> URL { URL(fileURLWithPath: path, isDirectory: false) }

    /// Resolves `.` and `..` by reading the text alone. The system's own standardising
    /// looks at the disk to do it, which is exactly what must not happen per tracked file.
    static func lexicallyNormalized(_ path: String) -> String {
        var parts: [Substring] = []
        for part in path.split(separator: "/", omittingEmptySubsequences: true) {
            if part == "." { continue }
            if part == ".." { if !parts.isEmpty { parts.removeLast() }; continue }
            parts.append(part)
        }
        return (path.hasPrefix("/") ? "/" : "") + parts.joined(separator: "/")
    }
}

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
