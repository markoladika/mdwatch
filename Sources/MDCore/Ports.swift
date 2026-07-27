import Foundation

// REQ-704 — host capabilities behind protocols.
//
// MDCore states what it needs; MDPlatform supplies it; the composition root injects it.
// Nothing here references UserDefaults, DispatchSource, AppKit or WebKit.

/// Reading and writing document files.
public protocol FileSystemPort {
    /// Returns the file's contents, or throws if it cannot be read.
    func read(_ url: URL) throws -> String
    /// Writes atomically — the whole file lands or none of it does.
    func writeAtomically(_ contents: String, to url: URL) throws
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
    func presentError(_ message: String)
}
