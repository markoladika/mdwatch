import XCTest
@testable import MDCore

// The document's rules, against an in-memory disk: what is open, what is unsaved, and
// what happens when the file changes underneath.

final class DocumentModelTests: XCTestCase {

    private let url = URL.file("/tmp/notes.md")
    private let other = URL.file("/tmp/other.md")

    private func make(_ contents: String = "hello") -> (DocumentModel, FakeFileSystem, () -> [DocumentEvent]) {
        let fs = FakeFileSystem()
        fs.files[url] = contents
        fs.files[other] = "other"
        let model = DocumentModel(fileSystem: fs)
        var events: [DocumentEvent] = []
        model.onEvent = { events.append($0) }
        return (model, fs, { events })
    }

    func testOpenAnnouncesLoadingThenLoads() {
        let (model, _, events) = make()
        model.open(url)
        XCTAssertEqual(events(), [.loading(url), .load("hello")])
        XCTAssertFalse(model.isDirty)
        XCTAssertEqual(model.synced?.text, "hello")
    }

    func testAFileThatCannotBeReadFailsWithoutClearingWhatIsOpen() {
        let (model, _, events) = make()
        let missing = URL.file("/tmp/missing.md")
        model.open(missing)
        guard case .failed(.cannotRead(let failed, _))? = events().last else { return XCTFail("\(events())") }
        XCTAssertEqual(failed, missing)
        XCTAssertEqual(model.currentURL, missing, "the host decides what to show; a retry reopens it")
    }

    func testASlowDriveSaysSoInWords() {
        let (model, fs, events) = make()
        fs.failNextRun = FileSystemError.timedOut
        model.open(url)
        guard case .failed(.cannotRead(_, let why))? = events().last else { return XCTFail() }
        XCTAssertTrue(why.contains("did not answer"), why)
    }

    /// REQ-131 — the user moved on while a dead volume timed out.
    func testALateReadForADocumentNoLongerOpenIsDropped() {
        let (model, fs, events) = make()
        fs.hold = true
        model.open(url)
        fs.hold = false
        model.open(other)
        fs.release()
        XCTAssertEqual(model.currentURL, other)
        XCTAssertEqual(events().filter { if case .load = $0 { return true } else { return false } }, [.load("other")])
    }

    func testCloseClears() {
        let (model, _, events) = make()
        model.open(url)
        model.close()
        XCTAssertNil(model.currentURL)
        XCTAssertEqual(events().last, .clear)
    }

    func testDirtyAndCleanAreReportedOnceEach() {
        let (model, _, events) = make()
        model.open(url)
        model.markDirty(); model.markDirty()
        model.markClean()
        XCTAssertEqual(events().filter { if case .dirtyChanged = $0 { return true } else { return false } },
                       [.dirtyChanged(true), .dirtyChanged(false)])
    }

    func testNothingIsDirtyWithNoDocument() {
        let (model, _, _) = make()
        model.markDirty()
        XCTAssertFalse(model.isDirty)
    }

    // MARK: - The file changes on disk

    /// REQ-204 — nothing unsaved: the disk's text simply replaces what is shown.
    func testExternalChangeToACleanDocumentReloads() {
        let (model, fs, events) = make()
        model.open(url)
        fs.files[url] = "agent wrote this"
        model.diskChanged()
        XCTAssertEqual(events().last, .reloadedFromDisk("agent wrote this"))
        XCTAssertEqual(model.lastWriter, .external)
        XCTAssertNil(model.conflict)
    }

    /// REQ-203 — a change notice with the same text is not a change.
    func testAChangeNoticeWithUnchangedTextIsIgnored() {
        let (model, _, events) = make()
        model.open(url)
        let before = events().count
        model.diskChanged()
        XCTAssertEqual(events().count, before)
    }

    /// Principle P4 — unsaved edits are NEVER discarded by someone else's write.
    func testExternalChangeToADirtyDocumentRaisesAConflictAndKeepsTheEdits() {
        let (model, fs, events) = make()
        model.open(url)
        model.markDirty()
        fs.files[url] = "agent wrote this"
        model.diskChanged()

        XCTAssertTrue(model.isDirty, "the edits are still there")
        XCTAssertEqual(model.conflict?.theirs.text, "agent wrote this")
        XCTAssertEqual(model.conflict?.reason, .changedWhileEditing)
        XCTAssertFalse(events().contains(.reloadedFromDisk("agent wrote this")))
        XCTAssertEqual(model.synced?.text, "hello", "the base is still what was loaded")
    }

    func testTakeTheirsLoadsTheDiskAndDropsTheEdits() {
        let (model, fs, events) = make()
        model.open(url)
        model.markDirty()
        fs.files[url] = "theirs"
        model.diskChanged()
        model.takeTheirs()

        XCTAssertFalse(model.isDirty)
        XCTAssertNil(model.conflict)
        XCTAssertEqual(model.synced?.text, "theirs")
        XCTAssertEqual(Array(events().suffix(2)), [.conflictCleared, .reloadedFromDisk("theirs")])
    }

    func testKeepMineMakesTheirsTheBaseAndStaysDirty() {
        let (model, fs, events) = make()
        model.open(url)
        model.markDirty()
        fs.files[url] = "theirs"
        model.diskChanged()
        model.keepMine()

        XCTAssertTrue(model.isDirty)
        XCTAssertNil(model.conflict)
        XCTAssertEqual(model.synced?.text, "theirs", "so the next save overwrites it knowingly")
        XCTAssertEqual(events().last, .conflictCleared)
    }

    func testAFileThatVanishedIsNotAConflict() {
        let (model, fs, events) = make()
        model.open(url)
        model.markDirty()
        fs.files[url] = nil
        let before = events().count
        model.diskChanged()
        XCTAssertEqual(events().count, before)
        XCTAssertTrue(model.isDirty)
    }

    func testALateChangeNoticeForAnotherDocumentIsDropped() {
        let (model, fs, events) = make()
        model.open(url)
        fs.hold = true
        fs.files[url] = "changed"
        model.diskChanged()
        fs.hold = false
        model.open(other)
        fs.release()
        XCTAssertFalse(events().contains(.reloadedFromDisk("changed")))
    }
}
