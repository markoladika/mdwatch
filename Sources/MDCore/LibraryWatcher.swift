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

    /// REQ-1720 — paths known to be unreadable, refreshed off the main thread.
    ///
    /// Existence is cached rather than asked for at draw time. `fileExists` on a stale
    /// network mount blocks for the mount's timeout, and the sidebar stats every visible
    /// row on every badge repaint — so one unreachable file froze the whole window,
    /// including the click that would have removed it.
    private var missing: Set<String> = []

    public var onChange: (() -> Void)?

    public init() {}

    /// Cheap enough to call from a draw callback: a set lookup, never I/O.
    public func isMissing(_ url: URL) -> Bool { missing.contains(url.path) }

    /// REQ-1761 — paths on a network volume, so the sidebar can mark them. Set from the
    /// same background sweep that computes `missing`; never asked at draw time.
    private var remote: Set<String> = []

    public func isRemote(_ url: URL) -> Bool { remote.contains(url.path) }

    public func setRemote(_ paths: Set<String>) {
        guard paths != remote else { return }
        remote = paths
        onChange?()
    }

    /// Replaces the whole set. Call from the main thread with the result of a
    /// background sweep. No-ops when nothing changed, so it will not thrash the outline.
    public func setMissing(_ paths: Set<String>) {
        guard paths != missing else { return }
        missing = paths
        onChange?()
    }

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
        var changed = refreshed.remove(url.path) != nil
        if missing.remove(url.path) != nil { changed = true }
        if changed { onChange?() }
    }
}
