import Foundation

// REQ-704 — host capabilities behind protocols.
//
// MDCore states what it needs; MDPlatform supplies it; the composition root injects it.
// Nothing here references UserDefaults, DispatchSource, AppKit or WebKit.

/// Reading and writing document files.
public protocol FileSystemPort {
    /// Immediate children of a directory, files and folders alike. Empty when the
    /// path is not a readable directory. REQ-1750.
    func contents(of url: URL) -> [URL]

    /// Returns the file's contents, or throws if it cannot be read.
    func read(_ url: URL) throws -> String
    /// REQ-131 — the same read, off the calling thread.
    ///
    /// Reading from a volume that has gone away blocks for the mount's timeout. Doing
    /// that on the main thread freezes the window, which is why opening used to be
    /// gated on a cached "is it missing" flag — a cache that went stale and refused to
    /// open files that were perfectly fine. Asynchronous reading removes the need for
    /// the gate entirely. The completion arrives on the main thread.
    func read(_ url: URL, completion: @escaping (Result<String, Error>) -> Void)
    /// Writes atomically — the whole file lands or none of it does.
    func writeAtomically(_ contents: String, to url: URL) throws
    /// REQ-124 — the same write, off the calling thread.
    ///
    /// Writing to a network volume can block for seconds; doing it on the main thread
    /// spins the beachball on every save. The completion arrives on the main thread so
    /// callers can touch UI state without hopping again.
    func writeAtomically(_ contents: String, to url: URL,
                         completion: @escaping (Error?) -> Void)
    func exists(_ url: URL) -> Bool
    /// REQ-1621 — when the file was last written, for the title line.
    func modificationDate(_ url: URL) -> Date?
}

/// Watching a single file for external change.
///
/// Implementations must survive atomic saves, which replace the inode (REQ-202).
public protocol WatcherPort {
    /// Begins watching `url`. Any previous watch is cancelled.
    /// `onChange` fires on the main queue.
    func watch(_ url: URL, onChange: @escaping () -> Void)
    func stop()
}

/// Small, durable key-value state: the tracked file list and last selection.
public protocol PreferencesPort {
    func stringArray(forKey key: String) -> [String]?
    func setStringArray(_ value: [String], forKey key: String)
    func string(forKey key: String) -> String?
    func setString(_ value: String?, forKey key: String)
}

/// Native file pickers and alerts.
public protocol DialogPort {
    /// Presents an open panel filtered to `allowedExtensions`. Empty means cancelled.
    func pickFiles(allowedExtensions: [String]) -> [URL]
    /// REQ-1750 — choose one directory. Nil when cancelled.
    func pickFolder(prompt: String) -> URL?
    func presentError(_ message: String)
}
