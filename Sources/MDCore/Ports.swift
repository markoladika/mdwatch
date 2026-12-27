import Foundation

// REQ-704 — host capabilities behind protocols.
//
// MDCore states what it needs; MDPlatform supplies it; the composition root injects it.
// Nothing here references UserDefaults, DispatchSource, AppKit or WebKit.

/// A file's text, and what is needed to write it back the way it was found.
public struct FileContents: Equatable {
    public let text: String
    public let modified: Date?
    /// `String.Encoding.rawValue` the file was read with, so a save keeps it.
    public let encoding: UInt

    public static let utf8: UInt = 4

    public init(text: String, modified: Date? = nil, encoding: UInt = FileContents.utf8) {
        self.text = text
        self.modified = modified
        self.encoding = encoding
    }
}

/// Enough to tell that a file changed without reading it.
public struct FileStamp: Equatable {
    public let modified: Date
    public let size: UInt64
    public init(modified: Date, size: UInt64) { self.modified = modified; self.size = size }
}

public enum FileSystemError: Error, Equatable {
    /// The call did not return before its deadline. The volume is slow or gone.
    case timedOut
    /// Too many earlier calls are still stuck; a new one would only join them.
    case busy
    /// The bytes are not text this app can show.
    case unreadable(String)
    /// The remote machine answered with an error, or did not answer.
    case remote(String)
}

/// How a guarded write ended.
public enum WriteOutcome: Equatable {
    case wrote(Date?)
    /// The file no longer holds what the writer last saw. Nothing was written; this is
    /// what is there.
    case refused(FileContents)
}

/// Files, wherever they live.
///
/// Every primitive BLOCKS and may block for a long time on a network volume. None may be
/// called on the main thread — the platform adapter traps if one is. `run` is the one way
/// to use them from the main thread: it runs the work elsewhere and answers on main, with
/// a deadline, so a dead volume costs a message rather than a frozen window.
public protocol FileSystemPort {
    func read(_ url: URL) throws -> FileContents
    /// Atomic: the whole file lands or none of it does. Returns the new modification date.
    @discardableResult
    func write(_ text: String, encoding: UInt, to url: URL) throws -> Date?
    /// Writes `text` only if the file still holds `base` (or already holds `text`, or is
    /// not there) — the check and the write as ONE call, so a file on another machine
    /// costs one trip, not three. `base` is nil for a file that was never read.
    func write(_ text: String, encoding: UInt, to url: URL, ifStill base: String?) throws -> WriteOutcome
    /// The lines containing `query` in each of `urls`; at most `limit` hits in all.
    func search(_ query: String, in urls: [URL], limit: Int) -> [SearchHit]
    /// Stamps for the files that exist; a missing file is simply absent from the answer.
    func stamps(of urls: [URL]) -> [URL: FileStamp]
    func exists(_ url: URL) -> Bool
    /// Immediate children of a directory. Empty when it is not a readable directory.
    func contents(of url: URL) -> [URL]
    func createDirectory(at url: URL) throws
    func move(_ url: URL, to destination: URL) throws
    /// Whether `delete` can put this file in a Trash, or will remove it for good.
    func hasTrash(for url: URL) -> Bool
    func delete(_ url: URL) throws

    /// Runs `work` off the main thread and delivers its result on the main thread.
    /// After `deadline` seconds the completion receives `.timedOut` and a late result
    /// is dropped.
    func run<T>(deadline: TimeInterval,
                _ work: @escaping () throws -> T,
                completion: @escaping (Result<T, Error>) -> Void)
}

public extension FileSystemPort {
    func write(_ text: String, encoding: UInt, to url: URL, ifStill base: String?) throws -> WriteOutcome {
        let disk = exists(url) ? try read(url) : nil
        guard Conflict.mayWrite(base: base, disk: disk?.text, mine: text) else { return .refused(disk!) }
        return .wrote(try write(text, encoding: encoding, to: url))
    }

    func search(_ query: String, in urls: [URL], limit: Int) -> [SearchHit] {
        var hits: [SearchHit] = []
        for url in urls where hits.count < limit {
            guard let text = try? read(url).text else { continue }
            hits += ContentSearch.lines(matching: query, in: text).map { SearchHit(url: url, line: $0.line, text: $0.text) }
        }
        return Array(hits.prefix(limit))
    }

    /// Long enough for a slow share, short enough that the user is told.
    static var defaultDeadline: TimeInterval { 5 }

    func run<T>(_ work: @escaping () throws -> T,
                completion: @escaping (Result<T, Error>) -> Void) {
        run(deadline: Self.defaultDeadline, work, completion: completion)
    }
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
