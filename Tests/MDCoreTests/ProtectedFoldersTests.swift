import XCTest
@testable import MDCore

// REQ-1780 — the background sweep must never touch a TCC-gated folder.

final class ProtectedFoldersTests: XCTestCase {

    private let home = URL(fileURLWithPath: "/Users/marko")

    func testGatesDocumentsDownloadsDesktop() {
        for folder in ["Documents", "Downloads", "Desktop"] {
            let url = URL(fileURLWithPath: "/Users/marko/\(folder)/notes.md")
            XCTAssertTrue(ProtectedFolders.isGated(url, home: home), "\(folder) must be gated")
        }
    }

    func testDoesNotGateOtherPlaces() {
        for path in ["/Users/marko/dev/a.md", "/Volumes/dev/a.md", "/tmp/a.md",
                     "/Users/marko/Projects/Documents-old/a.md"] {
            XCTAssertFalse(ProtectedFolders.isGated(URL(fileURLWithPath: path), home: home), path)
        }
    }

    /// A prefix match is not enough: `~/DocumentsBackup` is not `~/Documents`.
    func testDoesNotGateSimilarlyNamedSiblings() {
        XCTAssertFalse(ProtectedFolders.isGated(
            URL(fileURLWithPath: "/Users/marko/DocumentsBackup/a.md"), home: home))
    }

    /// The folder itself, with no file in it, is not something the sweep would stat.
    func testTheFolderItselfIsNotGated() {
        XCTAssertFalse(ProtectedFolders.isGated(
            URL(fileURLWithPath: "/Users/marko/Documents"), home: home))
    }

    func testAnotherUsersHomeIsNotGatedForUs() {
        XCTAssertFalse(ProtectedFolders.isGated(
            URL(fileURLWithPath: "/Users/someone/Documents/a.md"), home: home))
    }

    /// Traversal must not sneak past the check.
    func testResolvesBeforeComparing() {
        XCTAssertTrue(ProtectedFolders.isGated(
            URL(fileURLWithPath: "/Users/marko/dev/../Downloads/a.md"), home: home))
    }
}
