import Foundation

// REQ-118 — the home screen's memory.
//
// A most-recently-opened list, capped and persisted. Deliberately separate from the
// container list: containers are a library you curate, recents are a trail you leave.
// A file can be recent without being tracked, and tracked without being recent.

public final class RecentFiles {

    public static let limit = 10

    private let prefs: PreferencesPort
    private let key = "recentFiles"

    public init(preferences: PreferencesPort) { self.prefs = preferences }

    /// Newest first. Never longer than `limit`.
    public var paths: [String] {
        prefs.stringArray(forKey: key) ?? []
    }

    public var urls: [URL] { paths.map { URL(fileURLWithPath: $0) } }

    /// Moves a file to the front, or adds it. Opening something you opened before
    /// reorders rather than duplicates.
    public func record(_ url: URL) {
        var list = paths.filter { $0 != url.path }
        list.insert(url.path, at: 0)
        if list.count > Self.limit { list = Array(list.prefix(Self.limit)) }
        prefs.setStringArray(list, forKey: key)
    }

    public func forget(_ url: URL) {
        let list = paths.filter { $0 != url.path }
        guard list.count != paths.count else { return }
        prefs.setStringArray(list, forKey: key)
    }

    /// Drops entries that no longer exist.
    ///
    /// Takes a predicate rather than touching the filesystem: `MDCore` may not (REQ-704),
    /// and the caller already knows which paths are gated or unreachable — a file on a
    /// disconnected drive must NOT be forgotten just because it cannot be reached today.
    public func prune(exists: (URL) -> Bool) {
        let kept = paths.filter { exists(URL(fileURLWithPath: $0)) }
        guard kept.count != paths.count else { return }
        prefs.setStringArray(kept, forKey: key)
    }

    public func clear() { prefs.setStringArray([], forKey: key) }
}
