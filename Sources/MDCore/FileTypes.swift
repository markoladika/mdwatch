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
        guard parts.count >= 3, parts[1] == "Volumes" else { return nil }
        return "/Volumes/" + parts[2]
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
        let root = home.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        return names.contains { path.hasPrefix("\(root)/\($0)/") }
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
