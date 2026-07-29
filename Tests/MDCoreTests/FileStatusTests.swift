import XCTest
@testable import MDCore

// REQ-801 — per-file badges (REQ-1512, REQ-1513).

final class FileStatusTests: XCTestCase {

    private func url(_ name: String) -> URL { URL(fileURLWithPath: "/tmp/\(name)") }

    func testNoBadgeByDefault() {
        XCTAssertNil(FileStatus().badge(for: url("a.md")))
    }

    // REQ-1512 — only the open document can be unsaved.
    func testUnsavedBadgeFollowsTheOpenDocument() {
        let status = FileStatus()
        status.setDirty(url("a.md"), isDirty: true)
        XCTAssertEqual(status.badge(for: url("a.md")), .unsaved)
        XCTAssertNil(status.badge(for: url("b.md")))

        status.setDirty(url("a.md"), isDirty: false)
        XCTAssertNil(status.badge(for: url("a.md")))
    }

    func testSwitchingDocumentMovesTheUnsavedBadge() {
        let status = FileStatus()
        status.setDirty(url("a.md"), isDirty: true)
        status.setDirty(url("b.md"), isDirty: true)
        XCTAssertNil(status.badge(for: url("a.md")))
        XCTAssertEqual(status.badge(for: url("b.md")), .unsaved)
    }

    // REQ-1513 — the refresh badge persists until the file is opened.
    func testRefreshedBadgePersistsUntilOpened() {
        let status = FileStatus()
        status.markRefreshed(url("a.md"))
        XCTAssertEqual(status.badge(for: url("a.md")), .refreshed)

        status.markRefreshed(url("a.md"))               // repeated writes, one badge
        XCTAssertEqual(status.badge(for: url("a.md")), .refreshed)

        status.clearRefreshed(url("a.md"))
        XCTAssertNil(status.badge(for: url("a.md")))
    }

    func testUnsavedOutranksRefreshed() {
        let status = FileStatus()
        status.markRefreshed(url("a.md"))
        status.setDirty(url("a.md"), isDirty: true)
        XCTAssertEqual(status.badge(for: url("a.md")), .unsaved,
                       "your own unsaved work matters more than a stale refresh marker")
    }

    func testChangeNotificationsOnlyFireOnRealTransitions() {
        let status = FileStatus()
        var count = 0
        status.onChange = { count += 1 }

        status.markRefreshed(url("a.md"))   // 1
        status.markRefreshed(url("a.md"))   // no-op
        status.setDirty(url("a.md"), isDirty: true)   // 2
        status.setDirty(url("a.md"), isDirty: true)   // no-op
        status.clearRefreshed(url("b.md"))            // no-op

        XCTAssertEqual(count, 2)
    }

    // MARK: - REQ-1720 — cached existence, never asked for at draw time

    func testMissingDefaultsToFalse() {
        let s = FileStatus()
        XCTAssertFalse(s.isMissing(URL(fileURLWithPath: "/tmp/a.md")))
    }

    func testSetMissingMarksAndUnmarks() {
        let s = FileStatus()
        let a = URL(fileURLWithPath: "/Volumes/gone/a.md")
        s.setMissing([a.path])
        XCTAssertTrue(s.isMissing(a))
        s.setMissing([])
        XCTAssertFalse(s.isMissing(a))
    }

    /// The sweep runs on every reload; an unchanged result must not repaint the outline.
    func testSetMissingIsSilentWhenUnchanged() {
        let s = FileStatus()
        var fired = 0
        s.onChange = { fired += 1 }
        s.setMissing(["/x"])
        XCTAssertEqual(fired, 1)
        s.setMissing(["/x"])
        XCTAssertEqual(fired, 1, "an identical set must not notify")
    }

    /// Removing a row must drop its missing flag, or a re-added file stays red.
    func testForgetClearsMissing() {
        let s = FileStatus()
        let a = URL(fileURLWithPath: "/Volumes/gone/a.md")
        s.setMissing([a.path])
        s.forget(a)
        XCTAssertFalse(s.isMissing(a))
    }

    /// Missing and refreshed are independent: a file can be both.
    func testMissingAndRefreshedCoexist() {
        let s = FileStatus()
        let a = URL(fileURLWithPath: "/Volumes/gone/a.md")
        s.setMissing([a.path])
        s.markRefreshed(a)
        XCTAssertTrue(s.isMissing(a))
        XCTAssertEqual(s.badge(for: a), .refreshed)
    }
}
