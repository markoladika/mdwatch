import XCTest
@testable import MDPlatform
import MDCore

// The one watcher, against real files. T1.5 and T1.6 of the plan.

final class LibraryMonitorTests: XCTestCase {

    private let fs = FileSystemAdapter()

    private final class Seen {
        var changed: [String] = []
        var missing: Set<String> = []
        var onUpdate: (() -> Void)?
    }

    private func monitor(_ urls: [URL]) -> (LibraryMonitor, Seen) {
        let monitor = LibraryMonitor(fileSystem: fs, tick: 0.1)
        let seen = Seen()
        monitor.onUpdate = { changed, missing in
            seen.changed += changed.map(\.lastPathComponent)
            seen.missing = Set(missing.map { ($0 as NSString).lastPathComponent })
            seen.onUpdate?()
        }
        monitor.watch(urls)
        settle(0.4)          // the first pass only learns what is there
        return (monitor, seen)
    }

    private func settle(_ seconds: TimeInterval) {
        let done = expectation(description: "settle")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { done.fulfill() }
        wait(for: [done], timeout: seconds + 2)
    }

    private func waitUntil(_ what: String, timeout: TimeInterval = 1.0, _ condition: @escaping () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { settle(0.05) }
        XCTAssertTrue(condition(), "\(what) within \(timeout)s")
    }

    func testNothingIsReportedWhenNothingChanges() {
        let folder = TempFolder()
        let (monitor, seen) = monitor([folder.write("a.md", "one")])
        defer { monitor.stop() }
        settle(1.0)
        XCTAssertEqual(seen.changed, [])
        XCTAssertEqual(seen.missing, [])
    }

    func testAnInPlaceEditIsReportedWithinASecond() {
        let folder = TempFolder()
        let (monitor, seen) = monitor([folder.write("a.md", "one")])
        defer { monitor.stop() }
        folder.write("a.md", "one two")
        waitUntil("edit reported") { seen.changed == ["a.md"] }
    }

    /// REQ-202 — an atomic save replaces the inode; the old watcher needed a re-arm for it.
    func testAnAtomicReplaceIsReported() {
        let folder = TempFolder()
        let (monitor, seen) = monitor([folder.write("a.md", "one")])
        defer { monitor.stop() }
        folder.replace("a.md", "replaced")
        waitUntil("replace reported") { seen.changed == ["a.md"] }
    }

    func testDeleteIsMissingNotChangedAndReappearingIsChanged() {
        let folder = TempFolder()
        let (monitor, seen) = monitor([folder.write("a.md", "one")])
        defer { monitor.stop() }

        folder.delete("a.md")
        waitUntil("marked missing") { seen.missing == ["a.md"] }
        XCTAssertEqual(seen.changed, [], "a vanished file is not new contents")

        folder.write("a.md", "back")
        waitUntil("back and reported") { seen.missing.isEmpty && seen.changed == ["a.md"] }
    }

    /// A1 — a path that never exists used to be retried seven times a second on the main
    /// thread. It is now one entry in a pass.
    func testAPathThatNeverExistsIsMissingAndCostsNothingElse() {
        let folder = TempFolder()
        let real = folder.write("a.md", "one")
        let never = folder.url.appendingPathComponent("never.md")
        let (monitor, seen) = monitor([real, never])
        defer { monitor.stop() }

        waitUntil("marked missing") { seen.missing == ["never.md"] }
        folder.write("a.md", "one two")
        waitUntil("the real file still reports") { seen.changed == ["a.md"] }
    }

    func testTwoHundredFilesAndOnlyTheChangedOnesAreReported() {
        let folder = TempFolder()
        let files = (0..<200).map { folder.write("f\($0).md", "x") }
        let (monitor, seen) = monitor(files)
        defer { monitor.stop() }
        folder.write("f17.md", "changed")
        folder.write("f140.md", "changed")
        waitUntil("both reported") { Set(seen.changed) == ["f17.md", "f140.md"] }
    }

    /// T1.6 — one timer however many files, one queue per way of reaching them.
    func testOneTimerAndOneQueuePerTransport() {
        let folder = TempFolder()
        let files = (0..<40).map { folder.write("f\($0).md", "x") }
        let (monitor, _) = monitor(files + [URL.file("/Volumes/not-there-a/x.md"), URL.file("/Volumes/not-there-a/y.md")])
        defer { monitor.stop() }

        let asked = expectation(description: "diagnostics")
        monitor.diagnostics { timers, groups in
            XCTAssertEqual(timers, 1)
            XCTAssertEqual(groups, ["/Volumes/not-there-a", "local"])
            asked.fulfill()
        }
        wait(for: [asked], timeout: 2)
    }

    func testAFileNoLongerWatchedIsNoLongerReported() {
        let folder = TempFolder()
        let a = folder.write("a.md", "one"), b = folder.write("b.md", "one")
        let (monitor, seen) = monitor([a, b])
        defer { monitor.stop() }
        monitor.watch([b])
        settle(0.3)
        folder.write("a.md", "changed")
        folder.write("b.md", "changed")
        waitUntil("b reported") { seen.changed.contains("b.md") }
        XCTAssertFalse(seen.changed.contains("a.md"))
    }
}
