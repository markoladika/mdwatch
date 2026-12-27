import XCTest
@testable import MDCore

final class VersionsTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_000)

    private func record(_ steps: [(String, FileVersion.Origin)]) -> [FileVersion] {
        var versions: [FileVersion] = []
        for (i, step) in steps.enumerated() {
            versions = VersionHistory.recording(step.0, origin: step.1, at: t0.addingTimeInterval(Double(i)), onto: versions)
        }
        return versions
    }

    func testTheFirstTextSeenIsTheOnlyVersionAndHasNothingBeforeIt() {
        let v = record([("a", .opened)])
        XCTAssertEqual(v.map(\.text), ["a"])
        XCTAssertNil(VersionHistory.previous(in: v))
    }

    func testAnAgentsChangeLeavesTheTextFromBeforeAsThePreviousVersion() {
        let v = record([("a", .opened), ("b", .disk)])
        XCTAssertEqual(v.map(\.text), ["b", "a"])
        XCTAssertEqual(VersionHistory.previous(in: v)?.text, "a")
    }

    func testSeeingTheSameTextAgainRecordsNothing() {
        let v = record([("a", .opened), ("a", .opened), ("a", .disk)])
        XCTAssertEqual(v.count, 1)
    }

    func testARunOfTheUsersOwnSavesIsOneVersion() {
        let v = record([("a", .opened), ("a1", .you), ("a2", .you), ("a3", .you)])
        XCTAssertEqual(v.map(\.text), ["a3", "a"])
    }

    func testSavesEitherSideOfAnAgentsChangeStaySeparate() {
        let v = record([("a", .opened), ("a1", .you), ("b", .disk), ("b1", .you)])
        XCTAssertEqual(v.map(\.text), ["b1", "b", "a1", "a"])
    }

    func testOnlyTheNewestFewAreKept() {
        let v = record((0..<40).map { ("text \($0)", .disk) })
        XCTAssertEqual(v.count, VersionHistory.limit)
        XCTAssertEqual(v.first?.text, "text 39")
    }

    func testAVeryLargeTextIsNotRemembered() {
        let v = record([(String(repeating: "x", count: VersionHistory.largestText + 1), .opened)])
        XCTAssertTrue(v.isEmpty)
    }
}

final class NavigationHistoryTests: XCTestCase {

    private let a = URL.file("/n/a.md"), b = URL.file("/n/b.md"), c = URL.file("/n/c.md")

    func testBackAndForwardWalkTheFilesInTheOrderShown() {
        var h = NavigationHistory()
        XCTAssertFalse(h.canGoBack)
        [a, b, c].forEach { h.visit($0) }
        XCTAssertEqual(h.back(), b)
        XCTAssertEqual(h.back(), a)
        XCTAssertNil(h.back())
        XCTAssertEqual(h.forward(), b)
        XCTAssertTrue(h.canGoForward)
    }

    func testOpeningSomethingAfterGoingBackDropsWhatWasAhead() {
        var h = NavigationHistory()
        [a, b].forEach { h.visit($0) }
        _ = h.back()
        h.visit(c)
        XCTAssertFalse(h.canGoForward)
        XCTAssertEqual(h.back(), a)
    }

    func testShowingTheSameFileAgainIsNotAStep() {
        var h = NavigationHistory()
        h.visit(a); h.visit(a)
        XCTAssertFalse(h.canGoBack)
    }

    func testAForgottenFileIsNotSomewhereToGoBackTo() {
        var h = NavigationHistory()
        [a, b, c].forEach { h.visit($0) }
        h.forget(b)
        XCTAssertEqual(h.back(), a)
    }
}

final class DocLinkTests: XCTestCase {

    private let doc = URL.file("/Users/m/dev/proj/docs/PLAN.md")

    func testARelativeLinkIsReadFromTheDocumentsFolder() {
        XCTAssertEqual(DocLink.parse("../notes/A%20B.md", from: doc),
                       .file(exact: "/Users/m/dev/proj/notes/A B.md", asWritten: "../notes/A B.md", anchor: nil))
    }

    func testAHeadingInAnotherFileTravelsAsAnAnchor() {
        XCTAssertEqual(DocLink.parse("STATUS.md#next-steps", from: doc),
                       .file(exact: "/Users/m/dev/proj/docs/STATUS.md", asWritten: "STATUS.md", anchor: "next-steps"))
    }

    func testALineStaysWithThePathForTheOpenRoute() {
        XCTAssertEqual(DocLink.parse("STATUS.md:42", from: doc),
                       .file(exact: "/Users/m/dev/proj/docs/STATUS.md:42", asWritten: "STATUS.md:42", anchor: nil))
        XCTAssertEqual(DocLink.parse("/x/STATUS.md#L7", from: doc),
                       .file(exact: "/x/STATUS.md#L7", asWritten: "/x/STATUS.md#L7", anchor: nil))
    }

    func testAHeadingInThisDocument() {
        XCTAssertEqual(DocLink.parse("#what-changed", from: doc), .anchor("what-changed"))
    }

    func testWebAndMailGoToTheSystem() {
        XCTAssertEqual(DocLink.parse("https://example.com/a.md", from: doc), .web(URL(string: "https://example.com/a.md")!))
        XCTAssertEqual(DocLink.parse("mailto:a@example.com", from: doc), .web(URL(string: "mailto:a@example.com")!))
    }

    func testAFileThatIsNotMarkdownGoesToTheSystem() {
        XCTAssertEqual(DocLink.parse("img/shot.png", from: doc), .other(URL.file("/Users/m/dev/proj/docs/img/shot.png")))
    }

    func testAnAbsolutePathAndAHomePathAreLeftAsWritten() {
        XCTAssertEqual(DocLink.parse("/abs/A.md", from: doc), .file(exact: "/abs/A.md", asWritten: "/abs/A.md", anchor: nil))
        XCTAssertEqual(DocLink.parse("~/notes/A.md", from: doc), .file(exact: "~/notes/A.md", asWritten: "~/notes/A.md", anchor: nil))
    }

    func testNothingAndABareHashAreNotLinks() {
        XCTAssertNil(DocLink.parse("  ", from: doc))
        XCTAssertNil(DocLink.parse("#", from: doc))
    }

    func testSlugMatchesHowHeadingsAreNamedInLinks() {
        XCTAssertEqual(DocLink.slug("What changed, and why?"), "what-changed-and-why")
        XCTAssertEqual(DocLink.slug("  S0–S8: done  "), "s0s8-done")
    }
}

final class ContentSearchTests: XCTestCase {

    func testFindsLinesWhateverTheCaseWithTheirNumbers() {
        let hits = ContentSearch.lines(matching: "Polling", in: "# Title\n\nno polling here\nother\nPOLLING again\n")
        XCTAssertEqual(hits.map(\.line), [3, 5])
        XCTAssertEqual(hits.first?.text, "no polling here")
    }

    func testAVeryShortQueryFindsNothing() {
        XCTAssertTrue(ContentSearch.lines(matching: "ab", in: "ab ab ab").isEmpty)
    }

    func testStopsAtTheLimitPerFile() {
        let text = Array(repeating: "match me", count: 50).joined(separator: "\n")
        XCTAssertEqual(ContentSearch.lines(matching: "match", in: text).count, ContentSearch.perFile)
    }

    func testALongLineIsCutAroundTheMatch() {
        let line = String(repeating: "a ", count: 300) + "needle" + String(repeating: " b", count: 300)
        let shown = ContentSearch.lines(matching: "needle", in: line)[0].text
        XCTAssertTrue(shown.contains("needle"))
        XCTAssertLessThan(shown.count, 170)
    }

    func testTheDefaultSearchOfAFileSystemReadsEachFile() {
        let fs = FakeFileSystem()
        let a = URL.file("/s/a.md"), b = URL.file("/s/b.md")
        fs.files[a] = "one\nthe needle\n"
        fs.files[b] = "nothing"
        XCTAssertEqual(fs.search("needle", in: [a, b, URL.file("/s/gone.md")], limit: 10),
                       [SearchHit(url: a, line: 2, text: "the needle")])
    }
}
