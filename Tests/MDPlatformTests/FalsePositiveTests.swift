import XCTest
@testable import MDPlatform

/// REQ-1730 — the polling fallback must not invent changes. A watcher that fires
/// spuriously would mark every file "an agent changed this", which is worse than
/// missing the badge entirely.
final class WatcherFalsePositiveTests: XCTestCase {

    func testRemotePathFiresNothingWhenNothingChanges() throws {
        let mount = "/Volumes/dev"
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: mount, isDirectory: &isDir), isDir.boolValue else {
            throw XCTSkip("needs /Volumes/dev mounted")
        }
        let url = URL(fileURLWithPath: "\(mount)/.mdwatch-fp.md")
        try "steady".write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        Thread.sleep(forTimeInterval: 2)

        var fired = 0
        let watcher = FileWatcherAdapter()
        watcher.watch(url) { fired += 1 }
        defer { watcher.stop() }

        let idle = expectation(description: "waited")
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { idle.fulfill() }
        wait(for: [idle], timeout: 20)

        XCTAssertEqual(fired, 0, "watcher fired \(fired) times with no change")
    }
}
