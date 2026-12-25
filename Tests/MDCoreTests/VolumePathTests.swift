import XCTest
@testable import MDCore

// REQ-1761 — a disconnected drive is still a drive.

final class VolumePathTests: XCTestCase {

    func testExtractsTheVolume() {
        XCTAssertEqual(VolumePath.root(for: URL(fileURLWithPath: "/Volumes/dev/a/b.md")), "/Volumes/dev")
        XCTAssertEqual(VolumePath.root(for: URL(fileURLWithPath: "/Volumes/dev")), "/Volumes/dev",
                       "the volume root maps to itself")
    }

    func testLocalPathsHaveNoVolume() {
        XCTAssertNil(VolumePath.root(for: URL(fileURLWithPath: "/Users/x/a.md")))
        XCTAssertNil(VolumePath.root(for: URL(fileURLWithPath: "/tmp/a.md")))
    }

    /// The point of doing this on the path: it must still classify when unreachable.
    func testWorksForAnUnmountedVolume() {
        XCTAssertEqual(VolumePath.root(for: URL(fileURLWithPath: "/Volumes/gone-\(UUID())/x/a.md")).map { $0.hasPrefix("/Volumes/") },
                       true)
        XCTAssertTrue(VolumePath.isOnAVolume(URL(fileURLWithPath: "/Volumes/nothing-here/a.md")))
    }

    func testVolumeNamesWithSpaces() {
        XCTAssertEqual(VolumePath.root(for: URL(fileURLWithPath: "/Volumes/My Drive/a.md")), "/Volumes/My Drive")
    }
}
