import Foundation
import MDCore

// One way of reaching files. The local disk is one; a machine over ssh is another.
// Everything above FileSystemAdapter is unaware which is in use.
//
// All calls block. Paths are the transport's own: local paths for the local disk, the
// remote machine's paths for ssh.

protocol FileTransport {
    func read(_ path: String) throws -> FileContents
    func write(_ text: String, encoding: UInt, to path: String) throws -> Date?
    func stamps(of paths: [String]) throws -> [String: FileStamp]
    func exists(_ path: String) throws -> Bool
    /// Full paths of the visible children.
    func contents(of path: String) throws -> [String]
    func createDirectory(at path: String) throws
    func move(_ path: String, to destination: String) throws
    var hasTrash: Bool { get }
    func delete(_ path: String) throws
    /// Writes only if the file still holds `base` (see FileSystemPort).
    func write(_ text: String, encoding: UInt, to path: String, ifStill base: String?) throws -> WriteOutcome
    /// (path, line, text) for the lines containing `query`.
    func search(_ query: String, in paths: [String], limit: Int) throws -> [(path: String, line: Int, text: String)]
}

extension FileTransport {
    func write(_ text: String, encoding: UInt, to path: String, ifStill base: String?) throws -> WriteOutcome {
        let disk = try exists(path) ? try read(path) : nil
        guard Conflict.mayWrite(base: base, disk: disk?.text, mine: text) else { return .refused(disk!) }
        return .wrote(try write(text, encoding: encoding, to: path))
    }

    func search(_ query: String, in paths: [String], limit: Int) throws -> [(path: String, line: Int, text: String)] {
        var hits: [(String, Int, String)] = []
        for path in paths where hits.count < limit {
            guard let text = try? read(path).text else { continue }
            hits += ContentSearch.lines(matching: query, in: text).map { (path, $0.line, $0.text) }
        }
        return Array(hits.prefix(limit))
    }
}

struct LocalTransport: FileTransport {

    private var fm: FileManager { .default }

    func read(_ path: String) throws -> FileContents {
        let data = try Data(contentsOf: URL.file(path))
        let (text, encoding) = try TextCodec.decode(data)
        return FileContents(text: text, modified: modified(path), encoding: encoding)
    }

    func write(_ text: String, encoding: UInt, to path: String) throws -> Date? {
        try TextCodec.encode(text, encoding: encoding)
            .write(to: URL.file(path), options: .atomic)
        return modified(path)
    }

    func stamps(of paths: [String]) throws -> [String: FileStamp] {
        var out: [String: FileStamp] = [:]
        for path in paths {
            guard let a = try? fm.attributesOfItem(atPath: path),
                  let date = a[.modificationDate] as? Date,
                  let size = a[.size] as? UInt64 else { continue }
            out[path] = FileStamp(modified: date, size: size)
        }
        return out
    }

    func exists(_ path: String) throws -> Bool { fm.fileExists(atPath: path) }

    func contents(of path: String) throws -> [String] {
        try fm.contentsOfDirectory(at: URL(fileURLWithPath: path, isDirectory: true),
                                   includingPropertiesForKeys: nil,
                                   options: [.skipsHiddenFiles]).map(\.path)
    }

    func createDirectory(at path: String) throws {
        try fm.createDirectory(atPath: path, withIntermediateDirectories: true)
    }

    func move(_ path: String, to destination: String) throws {
        try fm.moveItem(atPath: path, toPath: destination)
    }

    var hasTrash: Bool { true }

    func delete(_ path: String) throws {
        let url = URL.file(path)
        do { try fm.trashItem(at: url, resultingItemURL: nil) }
        catch { try fm.removeItem(at: url) }      // a volume with no Trash
    }

    private func modified(_ path: String) -> Date? {
        (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }
}
