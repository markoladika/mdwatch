import XCTest
@testable import MDCore

// REQ-116 — renaming is the one place MDWatch moves something on disk.

final class RenameFileTests: XCTestCase {

    private let file = URL(fileURLWithPath: "/Users/x/Documents/MDWatch/STATUS.md")
    private func never(_ url: URL) -> Bool { false }

    func testRenamesWithinTheSameFolder() {
        guard case .success(let url) = RenameFile.destination(for: file, newName: "Plan", exists: never) else {
            return XCTFail("expected success")
        }
        XCTAssertEqual(url.path, "/Users/x/Documents/MDWatch/Plan.md")
    }

    /// Typing a bare title must not strip the extension off the file.
    func testKeepsTheOriginalExtension() {
        let mkd = URL(fileURLWithPath: "/a/notes.markdown")
        guard case .success(let url) = RenameFile.destination(for: mkd, newName: "diary", exists: never) else {
            return XCTFail("expected success")
        }
        XCTAssertEqual(url.lastPathComponent, "diary.markdown")
    }

    func testAcceptsAnExplicitExtension() {
        guard case .success(let url) = RenameFile.destination(for: file, newName: "Plan.markdown", exists: never) else {
            return XCTFail("expected success")
        }
        XCTAssertEqual(url.lastPathComponent, "Plan.markdown")
    }

    /// Committing without changing anything is not an error, but must not move the file.
    func testUnchangedIsRefused() {
        guard case .failure(.unchanged) = RenameFile.destination(for: file, newName: "STATUS", exists: never) else {
            return XCTFail("expected unchanged")
        }
    }

    func testEmptyIsRefused() {
        guard case .failure(.emptyName) = RenameFile.destination(for: file, newName: "   ", exists: never) else {
            return XCTFail("expected emptyName")
        }
    }

    func testWillNotOverwrite() {
        let taken = URL(fileURLWithPath: "/Users/x/Documents/MDWatch/Plan.md")
        guard case .failure(.alreadyExists(let u)) = RenameFile.destination(
            for: file, newName: "Plan", exists: { $0 == taken }) else {
            return XCTFail("expected alreadyExists")
        }
        XCTAssertEqual(u, taken)
    }

    /// A name must never become a path — the file stays in its folder.
    func testCannotEscapeTheFolder() {
        guard case .success(let url) = RenameFile.destination(
            for: file, newName: "../../../etc/passwd", exists: never) else {
            return XCTFail("expected a sanitised success")
        }
        XCTAssertEqual(url.deletingLastPathComponent().path, "/Users/x/Documents/MDWatch")
    }

    func testEditableTitleDropsTheExtension() {
        XCTAssertEqual(RenameFile.editableTitle(for: file), "STATUS")
        XCTAssertEqual(RenameFile.editableTitle(for: URL(fileURLWithPath: "/a/README")), "README")
    }

    /// The store must follow the file, or the container points at nothing.
    func testStoreFollowsTheRename() {
        let store = ContainerStore(preferences: FakePreferences())
        let c = store.createContainer(named: "N")
        let old = URL(fileURLWithPath: "/a/old.md")
        let new = URL(fileURLWithPath: "/a/new.md")
        _ = store.add([old], to: c.id)

        store.replacePath(old, with: new, in: c.id)

        XCTAssertEqual(store.container(c.id)?.paths, ["/a/new.md"])
    }

    func testReplacingAnUntrackedPathDoesNothing() {
        let store = ContainerStore(preferences: FakePreferences())
        let c = store.createContainer(named: "N")
        _ = store.add([URL(fileURLWithPath: "/a/one.md")], to: c.id)
        store.replacePath(URL(fileURLWithPath: "/a/other.md"),
                          with: URL(fileURLWithPath: "/a/new.md"), in: c.id)
        XCTAssertEqual(store.container(c.id)?.paths, ["/a/one.md"])
    }
}
