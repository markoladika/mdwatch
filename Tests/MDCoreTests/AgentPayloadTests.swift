import XCTest
@testable import MDCore

// REQ-801 — the payload format, tested as a pure function. No UI, no clipboard.

final class AgentPayloadTests: XCTestCase {

    private func makePayload(selection: String = "", selectionLocation: String = "",
                             changes: String = "", changedLines: String = "",
                             changesLocation: String = "",
                             includeChanges: Bool = true,
                             instruction: String = "Build this.") -> AgentPayload {
        AgentPayload(
            workingDirectory: URL(fileURLWithPath: "/repo"),
            file: URL(fileURLWithPath: "/repo/docs/REQUIREMENTS.md"),
            savedAt: Date(timeIntervalSince1970: 1_700_000_000),
            selection: selection, selectionLocation: selectionLocation,
            changes: changes, changedLines: changedLines, changesLocation: changesLocation,
            includeChanges: includeChanges, instruction: instruction)
    }

    // MARK: - Header

    func testHeaderCarriesBothPathsAndTheWorkingDirectory() {
        let text = makePayload(selection: "hello").render()
        XCTAssertTrue(text.contains("`/repo`"))
        XCTAssertTrue(text.contains("`docs/REQUIREMENTS.md`"))
        XCTAssertTrue(text.contains("`/repo/docs/REQUIREMENTS.md`"))
    }

    /// An agent's cwd may differ from the file's repo.
    func testFileOutsideTheWorkingDirectoryFallsBackToAbsolute() {
        var payload = makePayload(selection: "x")
        payload.file = URL(fileURLWithPath: "/elsewhere/notes.md")
        XCTAssertTrue(payload.render().contains("`/elsewhere/notes.md`"))
    }

    // MARK: - REQ-1620 — both sections, and the toggle

    func testSelectionAndChangesBothAppearWhenBothExist() {
        let text = makePayload(selection: "the passage", changes: "+ a line").render()
        XCTAssertTrue(text.contains("**Selected text**"))
        XCTAssertTrue(text.contains("**My changes**"))
        XCTAssertTrue(text.contains("the passage"))
        XCTAssertTrue(text.contains("+ a line"))
    }

    func testChangesAreOmittedWhenTheToggleIsOff() {
        let text = makePayload(selection: "the passage", changes: "+ a line",
                               includeChanges: false).render()
        XCTAssertTrue(text.contains("**Selected text**"))
        XCTAssertFalse(text.contains("**My changes**"))
        XCTAssertFalse(text.contains("+ a line"))
    }

    func testChangesAloneAreEnough() {
        let text = makePayload(changes: "+ a line").render()
        XCTAssertFalse(text.contains("**Selected text**"))
        XCTAssertTrue(text.contains("**My changes**"))
    }

    func testEmptyWhenNothingToSay() {
        XCTAssertTrue(makePayload().isEmpty)
        XCTAssertFalse(makePayload(selection: "x").isEmpty)
        XCTAssertFalse(makePayload(changes: "+ x").isEmpty)
    }

    /// Turning the toggle off with no selection leaves nothing — the send must be refused.
    func testTogglingChangesOffWithNoSelectionIsEmpty() {
        XCTAssertTrue(makePayload(changes: "+ x", includeChanges: false).isEmpty)
    }

    func testWhitespaceOnlyContentDoesNotCount() {
        XCTAssertTrue(makePayload(selection: "   \n  ", changes: "\n").isEmpty)
    }

    // MARK: - Locations

    func testLocationsAreReportedOnTheirSections() {
        let text = makePayload(selection: "p", selectionLocation: "lines 118–124",
                               changes: "+ x", changesLocation: "3 added · lines 92–96").render()
        XCTAssertTrue(text.contains("**Selected text** — lines 118–124"))
        XCTAssertTrue(text.contains("**My changes** — 3 added · lines 92–96"))
    }

    func testChangedLineListIsIncludedWithTheChanges() {
        let text = makePayload(changes: "+ x", changedLines: "118 + x").render()
        XCTAssertTrue(text.contains("Changed lines:"))
        XCTAssertTrue(text.contains("118 + x"))
    }

    // MARK: - Ordering and fencing

    func testInstructionIsAlwaysLast() {
        let text = makePayload(selection: "p", changes: "+ x", changedLines: "1 + x").render()
        let instruction = text.range(of: "**Instruction:**")!
        XCTAssertFalse(text[instruction.upperBound...].contains("**"),
                       "nothing may follow the instruction")
    }

    func testSelectionComesBeforeChanges() {
        let text = makePayload(selection: "p", changes: "+ x").render()
        XCTAssertTrue(text.range(of: "**Selected text**")!.lowerBound
                      < text.range(of: "**My changes**")!.lowerBound)
    }

    /// The content is Markdown and may hold its own fences.
    func testFenceOutrunsBackticksInTheContent() {
        XCTAssertTrue(makePayload(selection: "```swift\nlet x = 1\n```").render().contains("````"))
        XCTAssertTrue(makePayload(changes: "+ ```js").render().contains("````"))
    }

    func testPlainContentUsesThreeBackticks() {
        XCTAssertTrue(makePayload(selection: "just text").render().contains("```"))
    }

    func testByteCountMatchesRenderedOutput() {
        let payload = makePayload(selection: "x", changes: "+ y")
        XCTAssertEqual(payload.byteCount, payload.render().utf8.count)
    }
}
