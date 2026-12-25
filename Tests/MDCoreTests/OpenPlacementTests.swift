import XCTest
@testable import MDCore

// T6.1 and T6.2 — where an opened file goes, and what is greyed beside it.

final class OpenPlacementTests: XCTestCase {

    private let agents = Container(name: "prod_lead",
                                   paths: ["/dev/agents/prod_lead/STATUS.md", "/dev/agents/prod_lead/AGENT.md"])
    private var bound: Container {
        Container(name: "Plans", paths: ["/dev/fleet/plans/APP.md"], folders: ["/dev/fleet/plans"])
    }

    private func decide(_ path: String, _ containers: [Container], _ policy: PlacementPolicy = .containerPerFolder) -> Placement {
        OpenPlacement.decide(URL.file(path), containers: containers, policy: policy)
    }

    func testAlreadyTrackedStaysWhereItIs() {
        XCTAssertEqual(decide("/dev/agents/prod_lead/STATUS.md", [bound, agents]), .tracked(agents.id))
    }

    func testAFileFromABoundFolderIsAddedWithoutAsking() {
        let b = bound
        XCTAssertEqual(decide("/dev/fleet/plans/NEW.md", [agents, b]), .add(b.id))
    }

    func testABoundFolderCoversItsSubfoldersAndTheNearestWins() {
        let outer = Container(name: "Fleet", folders: ["/dev/fleet"])
        let inner = Container(name: "Plans", folders: ["/dev/fleet/plans"])
        XCTAssertEqual(decide("/dev/fleet/docs/deep/X.md", [inner, outer]), .add(outer.id))
        XCTAssertEqual(decide("/dev/fleet/plans/X.md", [outer, inner]), .add(inner.id))
        XCTAssertEqual(decide("/dev/fleet-other/X.md", [outer, inner]), .create(name: "fleet-other", folder: "/dev/fleet-other"))
    }

    /// The switch is off: the file is shown beside its neighbours, and nothing is added.
    func testAFileBesideTrackedFilesButNotBoundIsPreviewedThere() {
        XCTAssertEqual(decide("/dev/agents/prod_lead/DECISIONS.md", [agents]), .preview(under: agents.id))
    }

    func testAFolderNothingKnowsFollowsTheSetting() {
        let path = "/dev/agents/prod_qa/STATUS.md"
        XCTAssertEqual(decide(path, [agents], .containerPerFolder), .create(name: "prod_qa", folder: "/dev/agents/prod_qa"))
        XCTAssertEqual(decide(path, [agents], .previewOnly), .preview(under: nil))
        XCTAssertEqual(decide(path, [agents], .firstContainer), .add(agents.id))
        XCTAssertEqual(decide(path, [], .firstContainer), .create(name: "Opened", folder: nil))
    }

    func testAFolderNameThatSaysNothingBorrowsTheOneAbove() {
        XCTAssertEqual(OpenPlacement.containerName(for: "/dev/fleet/plans"), "fleet plans")
        XCTAssertEqual(OpenPlacement.containerName(for: "/dev/agents/prod_lead"), "prod_lead")
        XCTAssertEqual(OpenPlacement.containerName(for: "/docs"), "docs")
    }

    // MARK: - Neighbours

    func testNeighboursAreTheOtherMarkdownInTheSameFoldersByName() {
        let listing = ["/dev/agents/prod_lead": ["STATUS.md", "MEMORY.md", "AGENT.md", "notes.txt", "run.log", "DECISIONS.md", "assessments"]
            .map { URL.file("/dev/agents/prod_lead/\($0)") }]
        XCTAssertEqual(Neighbours.of(agents, listing: listing).map(\.lastPathComponent),
                       ["DECISIONS.md", "MEMORY.md", "notes.txt"])
    }

    func testNeighboursComeFromBoundFoldersToo() {
        let listing = ["/dev/fleet/plans": [URL.file("/dev/fleet/plans/APP.md"), URL.file("/dev/fleet/plans/B.md")],
                       "/dev/elsewhere": [URL.file("/dev/elsewhere/C.md")]]
        var c = bound
        c.folders.append("/dev/elsewhere")
        XCTAssertEqual(Neighbours.of(c, listing: listing).map(\.lastPathComponent), ["B.md", "C.md"])
    }

    func testAFolderNotListedYetSimplyHasNoNeighbours() {
        XCTAssertEqual(Neighbours.of(agents, listing: [:]), [])
    }

    func testTwoThousandFilesAreCappedAndSortedQuickly() {
        let files = (0..<2000).map { URL.file("/dev/agents/prod_lead/file\($0).md") }
        let started = Date()
        let rows = Neighbours.of(agents, listing: ["/dev/agents/prod_lead": files.shuffled()])
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.2)
        XCTAssertEqual(rows.count, Neighbours.rowLimit)
        XCTAssertEqual(rows.prefix(3).map(\.lastPathComponent), ["file0.md", "file1.md", "file2.md"])
    }

    // MARK: - Bound folders in the store

    func testBindingPersistsAndAFolderAnswersToOneContainer() {
        let prefs = FakePreferences()
        let store = ContainerStore(preferences: prefs)
        let a = store.createContainer(named: "A"), b = store.createContainer(named: "B")
        store.setBound(true, folder: "/dev/x", to: a.id)
        store.setBound(true, folder: "/dev/x", to: b.id)

        let reloaded = ContainerStore(preferences: prefs)
        XCTAssertEqual(reloaded.container(a.id)?.folders, [])
        XCTAssertEqual(reloaded.container(b.id)?.folders, ["/dev/x"])

        reloaded.setBound(false, folder: "/dev/x", to: b.id)
        XCTAssertEqual(ContainerStore(preferences: prefs).container(b.id)?.folders, [])
    }

    func testContainersSavedBeforeFoldersExistedStillLoad() {
        let prefs = FakePreferences()
        prefs.strings["containers"] = #"[{"id":"DF67C107-7B7F-43C4-8719-9F732657F894","name":"Old","paths":["/a.md"]}]"#
        let store = ContainerStore(preferences: prefs)
        XCTAssertEqual(store.containers.first?.name, "Old")
        XCTAssertEqual(store.containers.first?.folders, [])
        XCTAssertFalse(store.isReadOnlyAfterLoadFailure)
    }
}
