import Foundation
import MDCore

// REQ-704 — Foundation-backed FileSystemPort. No AppKit, no WebKit.

public struct FileSystemAdapter: FileSystemPort {

    public init() {}

    public func read(_ url: URL) throws -> String {
        try String(contentsOf: url, encoding: .utf8)
    }

    /// REQ-131 — reads on a background queue, answers on main.
    public func read(_ url: URL, completion: @escaping (Result<String, Error>) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let result: Result<String, Error>
            do { result = .success(try String(contentsOf: url, encoding: .utf8)) }
            catch { result = .failure(error) }
            DispatchQueue.main.async { completion(result) }
        }
    }

    /// REQ-102 — atomic. Replaces the inode, which is why the watcher re-arms (REQ-202).
    public func writeAtomically(_ contents: String, to url: URL) throws {
        try contents.write(to: url, atomically: true, encoding: .utf8)
    }

    /// REQ-124 — the write happens on a background queue; the answer comes back on main.
    ///
    /// `.userInitiated` rather than `.utility`: the user pressed Save and is waiting, so
    /// this should not queue behind the existence sweep.
    public func writeAtomically(_ contents: String, to url: URL,
                                completion: @escaping (Error?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var failure: Error?
            do { try contents.write(to: url, atomically: true, encoding: .utf8) }
            catch { failure = error }
            DispatchQueue.main.async { completion(failure) }
        }
    }

    /// REQ-1750 — one level only. Recursion would pull in `assessments/` and every
    /// other working directory an agent keeps; the point is the agent's own notes.
    public func contents(of url: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles])) ?? []
    }

    public func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    public func modificationDate(_ url: URL) -> Date? {
        try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
    }
}
