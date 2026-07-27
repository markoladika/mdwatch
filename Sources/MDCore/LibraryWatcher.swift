import Foundation

// REQ-1512 — watch every tracked file, not just the open one, so the sidebar can show
// which files an agent has changed while you were looking elsewhere.

public protocol MultiWatcherPort {
    /// Watches all of `urls`, replacing any previous set. `onChange` fires on the main
    /// queue with the URL that changed.
    func watchAll(_ urls: [URL], onChange: @escaping (URL) -> Void)
    func stopAll()
}

/// Per-file badges shown in the sidebar.
public enum FileBadge: Equatable {
    /// Unsaved edits in the open document (REQ-1512).
    case unsaved
    /// Changed on disk since you last looked. Cleared when the file is opened (REQ-1513).
    case refreshed
}

/// Tracks which files carry a badge. Portable — no platform types.
public final class FileStatus {

    private var refreshed: Set<String> = []
    private(set) public var dirtyPath: String?

    public var onChange: (() -> Void)?

    public init() {}

    public func badge(for url: URL) -> FileBadge? {
        if url.path == dirtyPath { return .unsaved }
        if refreshed.contains(url.path) { return .refreshed }
        return nil
    }

    /// REQ-1512 — only the open document can have unsaved edits.
    public func setDirty(_ url: URL?, isDirty: Bool) {
        let newValue = (isDirty && url != nil) ? url!.path : nil
        guard newValue != dirtyPath else { return }
        dirtyPath = newValue
        onChange?()
    }

    /// REQ-1513 — the file changed on disk while it was not the one being read.
    public func markRefreshed(_ url: URL) {
        guard !refreshed.contains(url.path) else { return }
        refreshed.insert(url.path)
        onChange?()
    }

    /// Opening a file is the acknowledgement — the badge goes away.
    public func clearRefreshed(_ url: URL) {
        guard refreshed.remove(url.path) != nil else { return }
        onChange?()
    }

    public func forget(_ url: URL) {
        if refreshed.remove(url.path) != nil { onChange?() }
    }
}
