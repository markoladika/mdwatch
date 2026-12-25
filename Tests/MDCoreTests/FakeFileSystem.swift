import Foundation
@testable import MDCore

/// An in-memory disk. `run` executes inline so tests stay linear; set `hold` to keep the
/// work back and act in the gap a slow drive would leave.
final class FakeFileSystem: FileSystemPort {
    var files: [URL: String] = [:]
    var encodings: [URL: UInt] = [:]
    var modified: [URL: Date] = [:]
    var writes: [(URL, String)] = []
    var failNextWrite = false
    var failNextRun: Error?
    /// Directory listing, so import tests can stage a tree.
    var dirs: [URL: [URL]] = [:]

    struct Missing: Error {}
    struct WriteFailed: Error {}

    /// What the NEXT read of a file returns, once — a read that started before a later
    /// write and comes back with the earlier text.
    var staleOnce: [URL: String] = [:]

    func read(_ url: URL) throws -> FileContents {
        if let stale = staleOnce.removeValue(forKey: url) { return FileContents(text: stale) }
        guard let text = files[url] else { throw Missing() }
        return FileContents(text: text, modified: modified[url], encoding: encodings[url] ?? FileContents.utf8)
    }

    func write(_ text: String, encoding: UInt, to url: URL) throws -> Date? {
        if failNextWrite { failNextWrite = false; throw WriteFailed() }
        files[url] = text
        encodings[url] = encoding
        writes.append((url, text))
        return modified[url]
    }

    func stamps(of urls: [URL]) -> [URL: FileStamp] {
        var out: [URL: FileStamp] = [:]
        for url in urls {
            if let text = files[url] {
                out[url] = FileStamp(modified: modified[url] ?? .distantPast, size: UInt64(text.utf8.count))
            }
        }
        return out
    }

    func exists(_ url: URL) -> Bool { files[url] != nil }
    func contents(of url: URL) -> [URL] { dirs[url] ?? [] }
    func createDirectory(at url: URL) throws {}
    func move(_ url: URL, to destination: URL) throws { files[destination] = files.removeValue(forKey: url) }
    func hasTrash(for url: URL) -> Bool { true }
    func delete(_ url: URL) throws { files[url] = nil }

    var hold = false
    private var held: [() -> Void] = []

    func run<T>(deadline: TimeInterval, _ work: @escaping () throws -> T,
                completion: @escaping (Result<T, Error>) -> Void) {
        let go = { [self] in
            if let error = failNextRun { failNextRun = nil; completion(.failure(error)); return }
            completion(Result { try work() })
        }
        if hold { held.append(go) } else { go() }
    }

    /// Lets held work run, oldest first.
    func release() {
        let waiting = held
        held = []
        waiting.forEach { $0() }
    }
}
