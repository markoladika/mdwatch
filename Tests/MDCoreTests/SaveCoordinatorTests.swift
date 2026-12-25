import XCTest
@testable import MDCore

// The one path to disk. Each test is one way a save can go, including the ways that used
// to lose work.

final class SaveCoordinatorTests: XCTestCase {

    private let url = URL.file("/tmp/notes.md")
    private let other = URL.file("/tmp/other.md")

    private final class Rig {
        let fs = FakeFileSystem()
        let model: DocumentModel
        let saver: SaveCoordinator
        var events: [DocumentEvent] = []
        var outcomes: [SaveOutcome] = []
        /// What the editor holds; handed over when the model asks for it.
        var editorText = "edited"
        var answerRequests = true

        init() {
            model = DocumentModel(fileSystem: fs)
            saver = SaveCoordinator(document: model)
            model.onEvent = { [unowned self] event in
                events.append(event)
                if event == .requestContent, answerRequests { saver.submitContent(editorText) }
            }
        }

        func save() { saver.save { [unowned self] in outcomes.append($0) } }
    }

    private func rig(_ contents: String = "hello") -> Rig {
        let r = Rig()
        r.fs.files[url] = contents
        r.fs.files[other] = "other"
        r.model.open(url)
        r.model.markDirty()
        return r
    }

    // REQ-102, REQ-103
    func testSaveWritesTheEditorsTextAndClearsDirty() {
        let r = rig()
        r.save()
        XCTAssertEqual(r.fs.files[url], "edited")
        XCTAssertEqual(r.outcomes, [.saved])
        XCTAssertFalse(r.model.isDirty)
        XCTAssertEqual(r.model.lastWriter, .you)
        XCTAssertTrue(r.events.contains(.saved))
    }

    func testNothingIsWrittenUntilTheEditorAnswers() {
        let r = rig()
        r.answerRequests = false
        r.save()
        XCTAssertTrue(r.fs.writes.isEmpty)
        XCTAssertTrue(r.outcomes.isEmpty, "whoever asked is still waiting — this is what quit waits on")
        XCTAssertTrue(r.saver.isSaving)

        r.saver.submitContent("edited")
        XCTAssertEqual(r.outcomes, [.saved])
    }

    func testSaveWithNothingOpenSaysSo() {
        let r = Rig()
        r.save()
        XCTAssertEqual(r.outcomes, [.nothingToSave])
    }

    /// REQ-1741 — the 52 KB tracker that became 8 bytes: the save was requested for A, the
    /// text arrived after B was opened, and it was written into B.
    func testASaveInFlightDuringASwitchWritesTheFileItWasRequestedFor() {
        let r = rig()
        r.answerRequests = false
        r.save()                                  // for notes.md
        r.model.open(other)                       // the user moves on
        r.saver.submitContent("edited notes")     // the text arrives late

        XCTAssertEqual(r.fs.files[url], "edited notes")
        XCTAssertEqual(r.fs.files[other], "other", "the newly opened file is untouched")
        XCTAssertEqual(r.outcomes, [.saved])
        XCTAssertEqual(r.model.synced?.text, "other", "the open document's state is not the saved one's")
    }

    /// B4 — an agent wrote the file after it was loaded. Nothing is written.
    func testDiskChangedBeforeSaveIsRefusedAndBothVersionsSurvive() {
        let r = rig()
        r.fs.files[url] = "agent wrote this"
        r.save()

        XCTAssertEqual(r.fs.files[url], "agent wrote this", "the agent's text is intact")
        XCTAssertTrue(r.fs.writes.isEmpty)
        XCTAssertEqual(r.outcomes, [.conflict])
        XCTAssertTrue(r.model.isDirty, "and so are the user's edits")
        XCTAssertEqual(r.model.conflict?.reason, .changedBeforeSave)
        XCTAssertEqual(r.model.conflict?.theirs.text, "agent wrote this")
    }

    func testKeepMineThenSaveOverwritesKnowingly() {
        let r = rig()
        r.fs.files[url] = "agent wrote this"
        r.save()
        r.model.keepMine()
        r.save()
        XCTAssertEqual(r.fs.files[url], "edited")
        XCTAssertEqual(r.outcomes, [.conflict, .saved])
    }

    /// The disk already holds exactly what would be written: not a conflict.
    func testSavingTextTheDiskAlreadyHasSucceeds() {
        let r = rig()
        r.fs.files[url] = "edited"
        r.save()
        XCTAssertEqual(r.outcomes, [.saved])
    }

    func testAFailedWriteKeepsTheDocumentDirtyAndASecondSaveWorks() {
        let r = rig()
        r.fs.failNextWrite = true
        r.save()

        guard case .failed? = r.outcomes.first else { return XCTFail("\(r.outcomes)") }
        XCTAssertTrue(r.model.isDirty)
        XCTAssertEqual(r.fs.files[url], "hello")
        XCTAssertEqual(r.model.synced?.text, "hello")

        r.save()
        XCTAssertEqual(r.outcomes.last, .saved)
        XCTAssertEqual(r.fs.files[url], "edited")
    }

    func testRequestsWhileASaveIsInFlightShareItsOutcome() {
        let r = rig()
        r.answerRequests = false
        r.save(); r.save(); r.save()
        XCTAssertEqual(r.events.filter { $0 == .requestContent }.count, 1)
        r.saver.submitContent("edited")
        XCTAssertEqual(r.outcomes, [.saved, .saved, .saved])
        XCTAssertEqual(r.fs.writes.count, 1)
    }

    /// REQ-125 — our own write must not be read back as someone else's change.
    func testAChangeNoticeDuringOurOwnWriteIsNotAConflict() {
        let r = rig()
        r.answerRequests = false
        r.save()
        r.fs.hold = true
        r.saver.submitContent("edited")       // the write is now in flight
        r.fs.hold = false
        r.fs.files[url] = "edited"            // the bytes have landed
        r.model.reconcile(with: FileContents(text: "edited"))   // the monitor noticed first
        XCTAssertNil(r.model.conflict)
        XCTAssertFalse(r.events.contains(.reloadedFromDisk("edited")))
        r.fs.release()
        XCTAssertEqual(r.outcomes, [.saved])
    }

    /// Found by 20 saves in a row on s20: the monitor notices save N, the read it starts
    /// is slow, save N+1 lands meanwhile, and the read comes back with save N's text.
    /// Acting on it put old text back over new and dropped what was typed.
    func testAStaleReadThatArrivesAfterANewerSaveDoesNotPutOldTextBack() {
        let r = rig()
        r.editorText = "save 1"
        r.save()

        r.fs.hold = true
        r.model.diskChanged()                 // the monitor noticed save 1; its read is in flight
        r.fs.hold = false

        r.model.markDirty()
        r.editorText = "save 2"
        r.save()                              // save 2 lands while that read is still out
        let afterSave = r.events.count

        r.fs.staleOnce[r.model.currentURL!] = "save 1"   // what the slow read saw
        r.fs.release()

        XCTAssertFalse(r.events.dropFirst(afterSave).contains(.reloadedFromDisk("save 1")),
                       "old text was put back")
        XCTAssertEqual(r.model.synced?.text, "save 2")
        XCTAssertNil(r.model.conflict)
    }

    /// Found on a slow link to s20: the save did not answer within its deadline and was
    /// reported as failed, then the bytes landed. The app read its own text back as
    /// "changed on disk while you have unsaved edits".
    func testASaveThatTimedOutAndThenLandedIsASaveNotAConflict() {
        let r = rig()
        r.fs.failNextRun = FileSystemError.timedOut
        r.save()
        guard case .failed? = r.outcomes.first else { return XCTFail("\(r.outcomes)") }
        XCTAssertTrue(r.model.isDirty)

        r.fs.files[r.model.currentURL!] = "edited"          // the write lands after all
        r.model.diskChanged()

        XCTAssertNil(r.model.conflict)
        XCTAssertFalse(r.model.isDirty)
        XCTAssertEqual(r.model.synced?.text, "edited")
        XCTAssertEqual(r.events.last, .saved)
    }

    func testAfterATimedOutSaveSomeoneElsesChangeIsStillAConflict() {
        let r = rig()
        r.fs.failNextRun = FileSystemError.timedOut
        r.save()
        r.fs.files[r.model.currentURL!] = "an agent wrote this instead"
        r.model.diskChanged()
        XCTAssertEqual(r.model.conflict?.theirs.text, "an agent wrote this instead")
        XCTAssertTrue(r.model.isDirty)
    }

    func testTheEncodingTheFileWasReadWithIsKept() {
        let r = Rig()
        r.fs.files[url] = "caf\u{E9}"
        r.fs.encodings[url] = String.Encoding.isoLatin1.rawValue
        r.model.open(url)
        r.model.markDirty()
        r.save()
        XCTAssertEqual(r.fs.encodings[url], String.Encoding.isoLatin1.rawValue)
    }

    func testFiftySaveAndSwitchCyclesLeaveEveryFileWithItsOwnText() {
        let r = Rig()
        let files = (0..<5).map { URL.file("/tmp/f\($0).md") }
        files.forEach { r.fs.files[$0] = "start" }
        for cycle in 0..<50 {
            let file = files[cycle % 5]
            r.model.open(file)
            r.model.markDirty()
            r.editorText = "\(file.lastPathComponent) cycle \(cycle)"
            r.answerRequests = false
            r.save()
            r.model.open(files[(cycle + 1) % 5])          // switch before the text arrives
            r.saver.submitContent(r.editorText)
        }
        for (i, file) in files.enumerated() {
            XCTAssertEqual(r.fs.files[file], "f\(i).md cycle \(45 + i)")
        }
        XCTAssertEqual(r.outcomes.filter { $0 == .saved }.count, 50)
    }
}

final class ConflictTests: XCTestCase {

    func testUntouchedDiskMayBeWritten() {
        XCTAssertTrue(Conflict.mayWrite(base: "a", disk: "a", mine: "b"))
    }

    func testChangedDiskMayNot() {
        XCTAssertFalse(Conflict.mayWrite(base: "a", disk: "theirs", mine: "b"))
    }

    func testMissingFileMayBeWritten() {
        XCTAssertTrue(Conflict.mayWrite(base: "a", disk: nil, mine: "b"))
        XCTAssertTrue(Conflict.mayWrite(base: nil, disk: nil, mine: "b"))
    }

    func testDiskAlreadyHoldingMineIsNotAConflict() {
        XCTAssertTrue(Conflict.mayWrite(base: "a", disk: "b", mine: "b"))
    }

    func testAFileThatAppearedWhereNoneWasReadMayNotBeOverwritten() {
        XCTAssertFalse(Conflict.mayWrite(base: nil, disk: "surprise", mine: "b"))
    }
}
