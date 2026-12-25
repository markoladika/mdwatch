import XCTest
@testable import MDCore

final class LocationsTests: XCTestCase {

    private let s20 = Location(name: "s20", localRoot: "/Volumes/dev/", remoteRoot: "/home/marko/dev",
                               mountURL: "smb://marko@host/dev", sshHost: "s20-raw", aliases: ["S20.local"])

    func testMapsBothWays() {
        XCTAssertEqual(s20.remotePath(forLocal: "/Volumes/dev/hub/APP.md"), "/home/marko/dev/hub/APP.md")
        XCTAssertEqual(s20.localPath(forRemote: "/home/marko/dev/hub/APP.md"), "/Volumes/dev/hub/APP.md")
    }

    func testTrailingSlashesAreNormalised() {
        XCTAssertEqual(s20.localRoot, "/Volumes/dev")
    }

    func testASiblingFolderWithTheSamePrefixIsNotInside() {
        XCTAssertFalse(s20.holds(local: "/Volumes/dev2/a.md"))
        XCTAssertNil(s20.localPath(forRemote: "/home/marko/development/a.md"))
    }

    func testAnswersToItsNamesWhateverTheCase() {
        XCTAssertTrue(s20.answers(to: "S20"))
        XCTAssertTrue(s20.answers(to: "s20-raw"))
        XCTAssertTrue(s20.answers(to: "s20.LOCAL"))
        XCTAssertFalse(s20.answers(to: "hostinger"))
    }

    func testStoreRoundTripsAndPicksTheDeepestRoot() {
        let prefs = FakePreferences()
        let inner = Location(name: "inner", localRoot: "/Volumes/dev/hub")
        LocationStore(preferences: prefs).replaceAll([s20, inner])

        let reloaded = LocationStore(preferences: prefs)
        XCTAssertEqual(reloaded.all, [s20, inner])
        XCTAssertEqual(reloaded.location(holding: "/Volumes/dev/hub/a.md")?.name, "inner")
        XCTAssertEqual(reloaded.location(holding: "/Volumes/dev/x.md")?.name, "s20")
        XCTAssertNil(reloaded.location(holding: "/Users/marko/a.md"))
    }
}
