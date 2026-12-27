import Foundation
import CryptoKit
import MDCore

// The earlier texts of each file, one small JSON file per document, on this Mac's own
// disk. Nothing is written beside the user's files, on this machine or any other.

public final class VersionStoreAdapter: VersionStorePort {

    private let directory: URL
    private let lock = NSLock()

    public init(directory: URL) {
        self.directory = directory
    }

    /// Named by a hash of the path: a path is too long, and too odd, to be a file name.
    private func file(for url: URL) -> URL {
        let digest = SHA256.hash(data: Data(url.path.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(digest + ".json", isDirectory: false)
    }

    public func versions(of url: URL) -> [FileVersion] {
        guard let data = try? Data(contentsOf: file(for: url)) else { return [] }
        return (try? JSONDecoder().decode([FileVersion].self, from: data)) ?? []
    }

    public func record(_ text: String, origin: FileVersion.Origin, at date: Date, of url: URL)
        -> (previous: FileVersion?, all: [FileVersion]) {
        lock.lock(); defer { lock.unlock() }
        let before = versions(of: url)
        let after = VersionHistory.recording(text, origin: origin, at: date, onto: before)
        if after != before { keep(after, of: url) }
        return (before.first, after)
    }

    func keep(_ versions: [FileVersion], of url: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(versions) else { return }
        try? data.write(to: file(for: url), options: .atomic)
    }
}
