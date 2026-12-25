import XCTest
@testable import MDPlatform
import MDCore

/// A real folder of real files, removed afterwards. No fakes of our own code.
final class TempFolder {
    let url: URL

    init() {
        url = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("mdw-test-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    @discardableResult
    func write(_ name: String, _ text: String) -> URL {
        let file = url.appendingPathComponent(name)
        try! text.write(to: file, atomically: false, encoding: .utf8)
        return file
    }

    /// Replace by rename, the way editors and agents usually save.
    func replace(_ name: String, _ text: String) {
        let file = url.appendingPathComponent(name)
        try! text.write(to: file, atomically: true, encoding: .utf8)
    }

    func delete(_ name: String) {
        try? FileManager.default.removeItem(at: url.appendingPathComponent(name))
    }

    /// A file that blocks forever when read, like a stale network mount.
    func fifo(_ name: String) -> URL {
        let file = url.appendingPathComponent(name)
        XCTAssertEqual(mkfifo(file.path, 0o644), 0)
        return file
    }
}

extension XCTestCase {
    /// Runs blocking file work the way the app does — off the main thread — and waits.
    func offMain<T>(_ fs: FileSystemAdapter, deadline: TimeInterval = 5,
                    _ work: @escaping () throws -> T) -> Result<T, Error> {
        let done = expectation(description: "file work")
        var answer: Result<T, Error>!
        fs.run(deadline: deadline, work) { answer = $0; done.fulfill() }
        wait(for: [done], timeout: deadline + 5)
        return answer
    }
}
