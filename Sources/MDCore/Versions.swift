import Foundation

// What a file said the earlier times it was seen here.
//
// An agent rewrites a file and the question is "what did it change?". The answer needs
// the text from before, so every text that reaches the editor — on opening, on a reload
// from disk, on a save — is remembered, a few per file. The change view compares the
// document with one of them.

public struct FileVersion: Codable, Equatable {
    public enum Origin: String, Codable {
        case opened     // read when the file was opened
        case disk       // someone else changed the file while it was open
        case you        // saved from MDWatch
    }
    public let id: String
    public let seen: Date
    public let origin: Origin
    public let text: String

    public init(id: String = UUID().uuidString, seen: Date, origin: Origin, text: String) {
        self.id = id; self.seen = seen; self.origin = origin; self.text = text
    }
}

/// Where versions are kept. Blocking: call it inside `FileSystemPort.run`.
public protocol VersionStorePort {
    /// Newest first. Empty when the file has not been seen before.
    func versions(of url: URL) -> [FileVersion]
    /// Records `text` as the newest version (VersionHistory.recording) as one step, so two
    /// records of the same file cannot interleave. Returns what was newest before, and
    /// the versions as they are now.
    func record(_ text: String, origin: FileVersion.Origin, at date: Date, of url: URL)
        -> (previous: FileVersion?, all: [FileVersion])
}

public enum VersionHistory {

    public static let limit = 12
    /// A file larger than this is not remembered: the store is for documents, not dumps.
    public static let largestText = 1_000_000

    /// `versions` with `text` recorded as the newest — or unchanged when there is nothing
    /// new to record.
    public static func recording(_ text: String, origin: FileVersion.Origin, at date: Date,
                                 onto versions: [FileVersion]) -> [FileVersion] {
        guard text.utf8.count <= largestText else { return versions }
        if versions.first?.text == text { return versions }
        var out = versions
        // Autosave writes every few seconds. A run of the user's own saves is one version
        // — what matters is the text before they started and the text now.
        if origin == .you, out.first?.origin == .you { out.removeFirst() }
        out.insert(FileVersion(seen: date, origin: origin, text: text), at: 0)
        return Array(out.prefix(limit))
    }

    /// The version a change view starts with: the one before the newest.
    public static func previous(in versions: [FileVersion]) -> FileVersion? {
        versions.count > 1 ? versions[1] : nil
    }
}
