import XCTest
@testable import MDCore

// REQ-801 — the portable core, tested against fakes. No GUI, no real filesystem.
// This file is the proof of Phase 1 exit criterion 4.

// MARK: - Fakes

final class FakeFileSystem: FileSystemPort {
    var files: [URL: String] = [:]
    var writes: [(URL, String)] = []
    var failNextWrite = false

    struct Missing: Error {}
    struct WriteFailed: Error {}

    func read(_ url: URL) throws -> String {
        guard let contents = files[url] else { throw Missing() }
        return contents
    }

    func writeAtomically(_ contents: String, to url: URL) throws {
        if failNextWrite { failNextWrite = false; throw WriteFailed() }
        files[url] = contents
        writes.append((url, contents))
    }

    func exists(_ url: URL) -> Bool { files[url] != nil }

    var modified: [URL: Date] = [:]
    func modificationDate(_ url: URL) -> Date? { modified[url] }
}

final class FakeWatcher: WatcherPort {
    private(set) var watching: URL?
    private var onChange: (() -> Void)?

    func watch(_ url: URL, onChange: @escaping () -> Void) {
        watching = url
        self.onChange = onChange
    }

    func stop() { watching = nil; onChange = nil }

    /// Simulates an external write.
    func fire() { onChange?() }
}

// MARK: - Tests

final class DocumentModelTests: XCTestCase {

    private let url = URL(fileURLWithPath: "/tmp/notes.md")

    private func makeModel(contents: String = "hello")
        -> (DocumentModel, FakeFileSystem, FakeWatcher, () -> [DocumentEvent]) {
        let fs = FakeFileSystem()
        fs.files[url] = contents
        let watcher = FakeWatcher()
        let model = DocumentModel(fileSystem: fs, watcher: watcher)
        var events: [DocumentEvent] = []
        model.onEvent = { events.append($0) }
        return (model, fs, watcher, { events })
    }

    // REQ-102
    func testOpenLoadsContentAndWatches() {
        let (model, _, watcher, events) = makeModel()
        model.open(url)
        XCTAssertEqual(events(), [.load("hello")])
        XCTAssertEqual(watcher.watching, url)
        XCTAssertFalse(model.isDirty)
    }

    // REQ-103 — the only path to disk is an explicit save.
    func testNothingIsWrittenWithoutSave() {
        let (model, fs, _, _) = makeModel()
        model.open(url)
        model.markDirty()
        XCTAssertTrue(fs.writes.isEmpty)
    }

    // REQ-102
    func testSaveWritesAtomicallyAndClearsDirty() {
        let (model, fs, _, events) = makeModel()
        model.open(url)
        model.markDirty()
        XCTAssertTrue(model.isDirty)

        model.save()
        XCTAssertTrue(events().contains(.requestContent))

        model.submitContent("edited")
        XCTAssertEqual(fs.writes.count, 1)
        XCTAssertEqual(fs.files[url], "edited")
        XCTAssertFalse(model.isDirty)
        XCTAssertTrue(events().contains(.saved))
    }

    func testSaveFailureIsReportedAndKeepsDirty() {
        let (model, fs, _, events) = makeModel()
        model.open(url)
        model.markDirty()
        fs.failNextWrite = true

        model.save()
        model.submitContent("edited")

        XCTAssertTrue(model.isDirty, "a failed write must not clear the dirty flag")
        XCTAssertTrue(events().contains { if case .failed = $0 { return true }; return false })
    }

    // REQ-203 — our own write must not bounce back as an external change.
    func testOwnSaveDoesNotTriggerReload() {
        let (model, _, watcher, events) = makeModel()
        model.open(url)
        model.save()
        model.submitContent("edited")

        watcher.fire()

        XCTAssertFalse(events().contains { if case .reloadedFromDisk = $0 { return true }; return false })
    }

    // REQ-204 — disk always wins.
    func testExternalChangeReloadsWhenClean() {
        let (model, fs, watcher, events) = makeModel()
        model.open(url)
        fs.files[url] = "from the agent"

        watcher.fire()

        XCTAssertEqual(events().last, .reloadedFromDisk("from the agent", discardedUnsavedEdits: false))
    }

    // REQ-204 — reversed behaviour: unsaved edits are discarded, and we say so.
    func testExternalChangeDiscardsUnsavedEditsAndFlagsIt() {
        let (model, fs, watcher, events) = makeModel()
        model.open(url)
        model.markDirty()
        fs.files[url] = "from the agent"

        watcher.fire()

        XCTAssertEqual(events().last, .reloadedFromDisk("from the agent", discardedUnsavedEdits: true))
        XCTAssertFalse(model.isDirty, "reloading resets dirty — the buffer now matches disk")
    }

    // REQ-110 — guards user-initiated navigation only.
    func testCanDiscardBlocksWhenDirty() {
        let (model, _, _, _) = makeModel()
        model.open(url)
        XCTAssertTrue(model.canDiscard(for: .switchDocument))

        model.markDirty()
        XCTAssertFalse(model.canDiscard(for: .switchDocument))
        XCTAssertFalse(model.canDiscard(for: .quit))
    }

    // REQ-911 — with autosave on there is nothing to lose, so no prompt.
    func testAutosaveSuppressesTheGuard() {
        let (model, _, _, _) = makeModel()
        model.autosaveEnabled = true
        model.open(url)
        model.markDirty()
        XCTAssertTrue(model.canDiscard(for: .quit))
    }

    func testUnreadableFileClearsAndReportsWithoutCrashing() {
        let fs = FakeFileSystem()               // file absent
        let model = DocumentModel(fileSystem: fs, watcher: FakeWatcher())
        var events: [DocumentEvent] = []
        model.onEvent = { events.append($0) }

        model.open(url)

        XCTAssertTrue(events.contains(.clear))
        XCTAssertTrue(events.contains { if case .failed = $0 { return true }; return false })
    }

    func testCloseStopsWatchingAndClears() {
        let (model, _, watcher, events) = makeModel()
        model.open(url)
        model.close()
        XCTAssertNil(watcher.watching)
        XCTAssertNil(model.currentURL)
        XCTAssertEqual(events().last, .clear)
    }
}

extension DocumentModelTests {

    /// BUG — switching files prompted "save changes?" with nothing edited.
    /// Undoing an edit must return the document to clean, or REQ-110 fires spuriously.
    func testEditingBackToTheOriginalClearsDirty() {
        let (model, _, _, _) = makeModel()
        model.open(url)

        model.markDirty()
        XCTAssertTrue(model.isDirty)
        XCTAssertFalse(model.canDiscard(for: .switchDocument))

        model.markClean()
        XCTAssertFalse(model.isDirty)
        XCTAssertTrue(model.canDiscard(for: .switchDocument),
                      "an undone edit must not prompt on navigation")
    }

    func testCleanIsIgnoredWithNoDocumentOpen() {
        let (model, _, _, _) = makeModel()
        model.markClean()
        XCTAssertFalse(model.isDirty)
    }
}

extension DocumentModelTests {

    // REQ-1621 — when the file was last written, and by whom as far as we can tell.

    func testOpeningReportsTheFilesModificationTimeWithNoAuthor() {
        let fs = FakeFileSystem()
        fs.files[url] = "hello"
        fs.modified[url] = Date(timeIntervalSince1970: 1_700_000_000)
        let model = DocumentModel(fileSystem: fs, watcher: FakeWatcher())

        model.open(url)

        XCTAssertEqual(model.lastModified, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(model.lastWriter, .unknown,
                       "opening tells us WHEN, never WHO")
    }

    func testSavingMarksUsAsTheWriter() {
        let fs = FakeFileSystem()
        fs.files[url] = "hello"
        let model = DocumentModel(fileSystem: fs, watcher: FakeWatcher())
        model.open(url)

        fs.modified[url] = Date(timeIntervalSince1970: 1_700_000_500)
        model.save()
        model.submitContent("edited")

        XCTAssertEqual(model.lastWriter, .you)
        XCTAssertEqual(model.lastModified, Date(timeIntervalSince1970: 1_700_000_500))
    }

    func testAnExternalWriteMarksItExternal() {
        let fs = FakeFileSystem()
        fs.files[url] = "hello"
        let watcher = FakeWatcher()
        let model = DocumentModel(fileSystem: fs, watcher: watcher)
        model.open(url)

        fs.files[url] = "from an agent"
        fs.modified[url] = Date(timeIntervalSince1970: 1_700_000_900)
        watcher.fire()

        XCTAssertEqual(model.lastWriter, .external)
        XCTAssertEqual(model.lastModified, Date(timeIntervalSince1970: 1_700_000_900))
    }

    func testClosingForgetsTheTimestamp() {
        let (model, _, _, _) = makeModel()
        model.open(url)
        model.close()
        XCTAssertNil(model.lastModified)
        XCTAssertEqual(model.lastWriter, .unknown)
    }
}
