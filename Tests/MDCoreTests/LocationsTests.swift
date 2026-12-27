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

    /// A machine with nothing mounted: all of it, under /ssh/<host>.
    func testAWholeMachineMapsEveryPathBothWays() {
        let box = Location.machine(named: "box", sshHost: "box-raw", home: "/home/me")
        XCTAssertEqual(box.localRoot, "/ssh/box-raw")
        XCTAssertEqual(box.localPath(forRemote: "/srv/notes/a.md"), "/ssh/box-raw/srv/notes/a.md")
        XCTAssertEqual(box.remotePath(forLocal: "/ssh/box-raw/srv/notes/a.md"), "/srv/notes/a.md")
        XCTAssertEqual(box.remotePath(forLocal: "/ssh/box-raw"), "/")
        XCTAssertNil(box.remotePath(forLocal: "/ssh/box-raw2/a.md"))
        XCTAssertTrue(box.answers(to: "box") && box.answers(to: "box-raw"))
        XCTAssertEqual(box.remoteHome, "/home/me")
        XCTAssertEqual(VolumePath.root(for: URL.file("/ssh/box-raw/srv/a.md")), "/ssh/box-raw")
    }

    func testALocationSavedBeforeHomeExistedStillLoads() {
        let prefs = FakePreferences()
        prefs.strings["locations"] = #"[{"id":"DF67C107-7B7F-43C4-8719-9F732657F894","name":"s20","localRoot":"/Volumes/dev","remoteRoot":"/home/marko/dev","aliases":[]}]"#
        XCTAssertEqual(LocationStore(preferences: prefs).all.first?.remoteHome, "/home/marko")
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
