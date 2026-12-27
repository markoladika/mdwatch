import XCTest
@testable import MDPlatform
import MDCore

// The one watcher, against real files. It is told about changes; it never polls.

final class LibraryMonitorTests: XCTestCase {

    private let fs = FileSystemAdapter()

    private final class Seen {
        var changed: [String] = []
        var missing: Set<String> = []
        var onUpdate: (() -> Void)?
    }

    private func monitor(_ urls: [URL]) -> (LibraryMonitor, Seen) {
        let monitor = LibraryMonitor(fileSystem: fs)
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

    private func waitUntil(_ what: String, timeout: TimeInterval = 2.0, _ condition: @escaping () -> Bool) {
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

    /// No timer at all: this Mac's files are reported by the system's file events.
    func testNothingIsPolled() {
        let folder = TempFolder()
        let (monitor, _) = monitor((0..<40).map { folder.write("f\($0).md", "x") })
        defer { monitor.stop() }
        let asked = expectation(description: "diagnostics")
        monitor.diagnostics { timers, groups, push in
            XCTAssertEqual(timers, 0)
            XCTAssertEqual(groups, ["local"])
            XCTAssertEqual(push, ["local"])
            asked.fulfill()
        }
        wait(for: [asked], timeout: 2)
    }

    /// What nothing reports on is looked at when asked — which the app does on coming to
    /// the front.
    func testRefreshLooksAtEverythingOnce() {
        let folder = TempFolder()
        let file = folder.write("a.md", "one")
        let (monitor, seen) = monitor([file])
        defer { monitor.stop() }
        monitor.stop()                       // no events any more
        monitor.watch([file]); settle(0.6)
        folder.write("a.md", "one two")
        monitor.refresh()
        waitUntil("found on refresh", timeout: 2) { seen.changed.contains("a.md") }
    }

    /// Renaming the folder a file is in says nothing to the file itself.
    func testRenamingTheFolderAboveMarksTheFileMissing() throws {
        let folder = TempFolder()
        try FileManager.default.createDirectory(at: folder.url.appendingPathComponent("proj/plans"), withIntermediateDirectories: true)
        let file = folder.write("proj/plans/a.md", "one")
        let (monitor, seen) = monitor([file])
        defer { monitor.stop() }
        try FileManager.default.moveItem(at: folder.url.appendingPathComponent("proj"), to: folder.url.appendingPathComponent("renamed"))
        waitUntil("marked missing", timeout: 3) { seen.missing == ["a.md"] }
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
