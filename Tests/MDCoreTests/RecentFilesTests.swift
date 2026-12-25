import XCTest
@testable import MDCore

// REQ-118 — the home screen's recent list.

final class RecentFilesTests: XCTestCase {

    private func make() -> RecentFiles { RecentFiles(preferences: FakePreferences()) }
    private func u(_ s: String) -> URL { URL(fileURLWithPath: s) }

    func testNewestFirst() {
        let r = make()
        r.record(u("/a.md")); r.record(u("/b.md")); r.record(u("/c.md"))
        XCTAssertEqual(r.paths, ["/c.md", "/b.md", "/a.md"])
    }

    /// Reopening a file reorders it rather than adding a second entry.
    func testReopeningMovesToFrontWithoutDuplicating() {
        let r = make()
        r.record(u("/a.md")); r.record(u("/b.md")); r.record(u("/a.md"))
        XCTAssertEqual(r.paths, ["/a.md", "/b.md"])
    }

    func testCapsAtTen() {
        let r = make()
        for i in 1...15 { r.record(u("/f\(i).md")) }
        XCTAssertEqual(r.paths.count, 10)
        XCTAssertEqual(r.paths.first, "/f15.md")
        XCTAssertEqual(r.paths.last, "/f6.md", "the oldest five must have fallen off")
    }

    func testForget() {
        let r = make()
        r.record(u("/a.md")); r.record(u("/b.md"))
        r.forget(u("/a.md"))
        XCTAssertEqual(r.paths, ["/b.md"])
    }

    /// The important one: a file on a disconnected drive must survive pruning.
    /// Forgetting it because the volume is asleep would empty the list on every trip.
    func testPruneKeepsWhatTheCallerSaysExists() {
        let r = make()
        r.record(u("/Volumes/dev/on-a-drive.md"))
        r.record(u("/tmp/deleted.md"))
        r.prune { $0.path != "/tmp/deleted.md" }
        XCTAssertEqual(r.paths, ["/Volumes/dev/on-a-drive.md"])
    }

    func testPruneIsSilentWhenNothingChanges() {
        let prefs = FakePreferences()
        let r = RecentFiles(preferences: prefs)
        r.record(u("/a.md"))
        let before = prefs.writes
        r.prune { _ in true }
        XCTAssertEqual(prefs.writes, before, "an unchanged prune must not write")
    }

    func testClear() {
        let r = make()
        r.record(u("/a.md"))
        r.clear()
        XCTAssertTrue(r.paths.isEmpty)
    }
}
