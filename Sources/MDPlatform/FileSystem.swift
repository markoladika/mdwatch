import Foundation
import MDCore

// REQ-704 — Foundation-backed FileSystemPort. No AppKit, no WebKit.

public struct FileSystemAdapter: FileSystemPort {

    public init() {}

    public func read(_ url: URL) throws -> String {
        try String(contentsOf: url, encoding: .utf8)
    }

    /// REQ-102 — atomic. Replaces the inode, which is why the watcher re-arms (REQ-202).
    public func writeAtomically(_ contents: String, to url: URL) throws {
        try contents.write(to: url, atomically: true, encoding: .utf8)
    }

    public func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    public func modificationDate(_ url: URL) -> Date? {
        try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
    }
}
