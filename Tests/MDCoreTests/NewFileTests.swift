import XCTest
@testable import MDCore

// REQ-112 — a typed title becomes a safe file inside the notes folder, or an explained refusal.

final class NewFileTests: XCTestCase {

    private let folder = URL(fileURLWithPath: "/Users/x/Documents/MDWatch")
    private func never(_ url: URL) -> Bool { false }

    func testAddsTheExtension() {
        XCTAssertEqual(NewFile.fileName(from: "Sprint plan"), "Sprint plan.md")
    }

    func testKeepsAnExistingMarkdownExtension() {
        XCTAssertEqual(NewFile.fileName(from: "notes.markdown"), "notes.markdown")
        XCTAssertEqual(NewFile.fileName(from: "notes.md"), "notes.md")
    }

    func testRejectsEmptyTitles() {
        XCTAssertNil(NewFile.fileName(from: "   "))
        XCTAssertNil(NewFile.fileName(from: ""))
        XCTAssertNil(NewFile.fileName(from: "..."))
    }

    /// The dangerous input: a name must never become a path.
    func testStripsPathSeparators() {
        XCTAssertEqual(NewFile.fileName(from: "a/b"), "a-b.md")
        XCTAssertEqual(NewFile.fileName(from: "../../etc/passwd"), "etc-passwd.md",
                       "safe AND readable — no leading debris")
        XCTAssertEqual(NewFile.fileName(from: "a:b"), "a-b.md")
    }

    func testHiddenFilesAreNotCreatable() {
        XCTAssertEqual(NewFile.fileName(from: ".secret"), "secret.md")
    }

    func testDestinationStaysInsideTheFolder() {
        guard case .success(let url) = NewFile.destination(title: "../escape", in: folder, exists: never) else {
            return XCTFail("expected a safe destination")
        }
        XCTAssertTrue(url.path.hasPrefix(folder.path + "/"), "escaped to \(url.path)")
    }

    func testRefusesToOverwrite() {
        let existing = folder.appendingPathComponent("taken.md")
        let result = NewFile.destination(title: "taken", in: folder, exists: { $0 == existing })
        guard case .failure(.alreadyExists(let u)) = result else {
            return XCTFail("expected alreadyExists, got \(result)")
        }
        XCTAssertEqual(u, existing)
    }

    func testEmptyTitleIsAFailureNotACrash() {
        guard case .failure(.emptyName) = NewFile.destination(title: "  ", in: folder, exists: never) else {
            return XCTFail("expected emptyName")
        }
    }

    /// A new note opens on a heading, not a blank page.
    func testBodyCarriesTheTitle() {
        XCTAssertEqual(NewFile.body(for: "Sprint plan.md"), "# Sprint plan\n\n")
    }

    /// The default is injected, not discovered — MDCore may not ask the system
    /// where home is. Falling back to it must not require any stored value.
    func testFallsBackToTheInjectedDefault() {
        let fallback = URL(fileURLWithPath: "/Users/x/Documents/MDWatch")
        let s = Settings(preferences: FakePreferences(), defaultNotesFolder: fallback)
        XCTAssertEqual(s.notesFolder, fallback)
        s.notesFolder = URL(fileURLWithPath: "/elsewhere")
        XCTAssertEqual(s.notesFolder.path, "/elsewhere")
    }
}
