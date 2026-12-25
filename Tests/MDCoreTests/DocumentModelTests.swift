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

    /// REQ-1750 — directory listing, driven from `dirs` so import tests can stage a tree.
    var dirs: [URL: [URL]] = [:]
    func contents(of url: URL) -> [URL] { dirs[url] ?? [] }

    func read(_ url: URL) throws -> String {
        guard let contents = files[url] else { throw Missing() }
        return contents
    }

    /// REQ-131 — the async variant. Synchronous callback keeps tests linear; set
    /// `deferRead` to hold it and simulate a slow volume.
    var deferRead = false
    var pendingRead: (() -> Void)?

    func read(_ url: URL, completion: @escaping (Result<String, Error>) -> Void) {
        let deliver = { [weak self] in
            guard let self else { return }
            do { completion(.success(try self.read(url))) }
            catch { completion(.failure(error)) }
        }
        if deferRead { pendingRead = deliver } else { deliver() }
    }

    func finishRead() { let r = pendingRead; pendingRead = nil; r?() }

    /// REQ-124 — the async variant. Calls back synchronously so tests stay linear;
    /// the real adapter hops to a background queue and returns on main.
    ///
    /// Set `deferCompletion` to hold the callback, so a test can act in the window
    /// between the bytes landing and the model being told — which is where REQ-125 lives.
    var deferCompletion = false
    var pendingCompletion: ((Error?) -> Void)?

    func writeAtomically(_ contents: String, to url: URL, completion: @escaping (Error?) -> Void) {
        do {
            try writeAtomically(contents, to: url)
            if deferCompletion { pendingCompletion = completion } else { completion(nil) }
        } catch {
            if deferCompletion { pendingCompletion = { _ in completion(error) } } else { completion(error) }
        }
    }

    func finishWrite(_ error: Error? = nil) {
        let c = pendingCompletion; pendingCompletion = nil; c?(error)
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

    // MARK: - REQ-1740 — the save round trip must complete

    /// `save()` only ASKS. Nothing reaches disk until the host forwards the request to
    /// the editor and the editor answers. 0.1.0 shipped without that forwarding, so
    /// neither Cmd-S nor autosave ever wrote a byte.
    func testSaveEmitsRequestContent() {
        let url = URL(fileURLWithPath: "/tmp/a.md")
        let fs = FakeFileSystem(); fs.files[url] = "hello"
        let model = DocumentModel(fileSystem: fs, watcher: FakeWatcher())
        model.open(url)

        var events: [DocumentEvent] = []
        model.onEvent = { events.append($0) }
        model.save()

        guard case .requestContent = events.first else {
            return XCTFail("save() must emit .requestContent, got \(events)")
        }
    }

    /// The other half: an answer must actually write, and settle the dirty flag.
    func testSubmitContentWritesAndClearsDirty() {
        let url = URL(fileURLWithPath: "/tmp/a.md")
        let fs = FakeFileSystem(); fs.files[url] = "hello"
        let model = DocumentModel(fileSystem: fs, watcher: FakeWatcher())
        model.open(url)
        model.markDirty()
        XCTAssertTrue(model.isDirty)

        model.submitContent("goodbye")

        XCTAssertEqual(fs.writes.last?.1, "goodbye", "submitContent must write what it was given")
        XCTAssertFalse(model.isDirty, "a completed save must clear the dirty flag")
    }

    /// No document open means nothing may be written, whatever arrives.
    func testSubmitContentDoesNothingWithNoDocument() {
        let fs = FakeFileSystem()
        let model = DocumentModel(fileSystem: fs, watcher: FakeWatcher())
        model.submitContent("should not be written")
        XCTAssertTrue(fs.writes.isEmpty)
    }

    // MARK: - REQ-1741 — a save must reach the file it was requested for

    /// The bug this guards: saving is a round trip, and the "Save?" prompt starts one
    /// and then immediately opens another document. Writing to `currentURL` when the
    /// answer arrives put one file's contents into another. Measured on a real file:
    /// a 52 KB tracker replaced by an 8-byte note.
    func testSaveWritesToTheFileItWasRequestedFor() {
        let a = URL(fileURLWithPath: "/tmp/a.md")
        let b = URL(fileURLWithPath: "/tmp/b.md")
        let fs = FakeFileSystem()
        fs.files[a] = "content of A"
        fs.files[b] = "content of B — must survive"
        let model = DocumentModel(fileSystem: fs, watcher: FakeWatcher())

        model.open(a)
        model.save()                       // asks for A's text…
        model.open(b)                      // …and the document switches before it arrives
        model.submitContent("A edited")    // the late answer

        XCTAssertEqual(fs.writes.last?.0, a, "the save must land on A, not on B")
        XCTAssertFalse(fs.writes.contains { $0.0 == b }, "B must never be written")
    }

    /// A farewell save must not mark the newly opened document clean or synced.
    func testLateSaveDoesNotDisturbTheNewDocument() {
        let a = URL(fileURLWithPath: "/tmp/a.md")
        let b = URL(fileURLWithPath: "/tmp/b.md")
        let fs = FakeFileSystem()
        fs.files[a] = "A"; fs.files[b] = "B"
        let model = DocumentModel(fileSystem: fs, watcher: FakeWatcher())

        model.open(a)
        model.save()
        model.open(b)
        model.markDirty()
        model.submitContent("A edited")

        XCTAssertTrue(model.isDirty, "B was edited; a save for A must not clear its dirty flag")
        XCTAssertEqual(model.currentURL, b)
    }

    /// The ordinary case still works: save the open document, to itself.
    func testNormalSaveStillWritesToTheOpenDocument() {
        let a = URL(fileURLWithPath: "/tmp/a.md")
        let fs = FakeFileSystem(); fs.files[a] = "before"
        let model = DocumentModel(fileSystem: fs, watcher: FakeWatcher())
        model.open(a)
        model.markDirty()
        model.save()
        model.submitContent("after")
        XCTAssertEqual(fs.writes.last?.0, a)
        XCTAssertEqual(fs.writes.last?.1, "after")
        XCTAssertFalse(model.isDirty)
    }

    // MARK: - REQ-125 — a save must not look like someone else's change

    /// The watcher fires when the bytes land, which on a network volume is well before
    /// the write completes. If the model has not yet recorded what it wrote, it sees its
    /// own save as an external change and discards the user's edits with a warning.
    func testWatcherFiringDuringOurOwnWriteIsNotExternal() {
        let url = URL(fileURLWithPath: "/tmp/a.md")
        let fs = FakeFileSystem(); fs.files[url] = "before"
        let watcher = FakeWatcher()
        let model = DocumentModel(fileSystem: fs, watcher: watcher)
        model.open(url)
        model.markDirty()

        fs.deferCompletion = true
        model.save()
        model.submitContent("after")        // bytes are on disk; completion is held

        var events: [DocumentEvent] = []
        model.onEvent = { events.append($0) }
        watcher.fire()                      // the watcher notices the write

        XCTAssertFalse(events.contains { if case .reloadedFromDisk = $0 { return true }; return false },
                       "our own write must not be reported as an external change")
        fs.finishWrite()
        XCTAssertFalse(model.isDirty)
    }

    /// A failed save must not leave the model believing the text reached disk.
    func testFailedSaveRestoresTheBaseline() {
        let url = URL(fileURLWithPath: "/tmp/a.md")
        let fs = FakeFileSystem(); fs.files[url] = "before"
        let model = DocumentModel(fileSystem: fs, watcher: FakeWatcher())
        model.open(url)
        model.markDirty()

        fs.failNextWrite = true
        model.save()
        model.submitContent("after")

        XCTAssertTrue(model.isDirty, "a failed save leaves the document dirty")
    }

    // MARK: - REQ-131 — opening is never gated on a cache

    /// A slow read must not deliver into a document the user has already left.
    func testSlowReadForAnAbandonedFileIsDiscarded() {
        let a = URL(fileURLWithPath: "/tmp/a.md")
        let b = URL(fileURLWithPath: "/tmp/b.md")
        let fs = FakeFileSystem()
        fs.files[a] = "content of A"; fs.files[b] = "content of B"
        let model = DocumentModel(fileSystem: fs, watcher: FakeWatcher())

        fs.deferRead = true
        model.open(a)                 // A's read is in flight

        fs.deferRead = false
        model.open(b)                 // the user moves on; B loads

        var events: [DocumentEvent] = []
        model.onEvent = { events.append($0) }
        fs.finishRead()               // A's read finally arrives

        XCTAssertTrue(events.isEmpty, "a read for an abandoned document must be discarded")
        XCTAssertEqual(model.currentURL, b)
    }

    /// A failed read reports, and leaves no stale content behind.
    func testFailedOpenClearsAndReports() {
        let missing = URL(fileURLWithPath: "/tmp/gone.md")
        let fs = FakeFileSystem()
        let model = DocumentModel(fileSystem: fs, watcher: FakeWatcher())
        var events: [DocumentEvent] = []
        model.onEvent = { events.append($0) }

        model.open(missing)

        XCTAssertTrue(events.contains { if case .failed = $0 { return true }; return false })
        XCTAssertTrue(events.contains { if case .clear = $0 { return true }; return false })
    }
}
