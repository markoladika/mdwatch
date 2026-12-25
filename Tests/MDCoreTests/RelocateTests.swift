import XCTest
@testable import MDCore

// A tracked file moved. It is re-pointed only when there is exactly one place it can be.

private final class Disk: ResolveProbe {
    var remote: [String] = []
    func exists(_ url: URL) -> Bool { false }
    func find(_ fragment: String, in location: Location) -> [URL] {
        remote.filter { $0.lowercased().contains(fragment.lowercased()) }
            .compactMap { location.localPath(forRemote: $0) }.map { URL.file($0) }
    }
    func spotlight(named name: String) -> [URL] { [] }
}

final class RelocateTests: XCTestCase {

    private let s20 = Location(name: "s20", localRoot: "/Volumes/dev", remoteRoot: "/home/marko/dev", sshHost: "s20-raw")
    private lazy var context = ResolveContext(home: URL(fileURLWithPath: "/Users/marko", isDirectory: true),
                                              locations: [s20], roots: [], containers: [])

    func testAFileWhoseFolderWasRenamedIsFoundInItsOneNewPlace() {
        let disk = Disk()
        disk.remote = ["/home/marko/dev/fleet/orchestration/docs/STATE-MODEL.md"]
        let old = "/Volumes/dev/hub/platform/fleet-engineering/orchestration/docs/STATE-MODEL.md"
        let plan = Relocate.plan(missing: [old], in: context, using: disk)
        XCTAssertEqual(plan.moves, [old: "/Volumes/dev/fleet/orchestration/docs/STATE-MODEL.md"])
        XCTAssertTrue(plan.undecided.isEmpty)
    }

    /// Two copies: an archive and the live one. Choosing is the user's call.
    func testTwoCandidatesAreNotGuessedBetween() {
        let disk = Disk()
        disk.remote = ["/home/marko/dev/fleet/plans/APP.md",
                       "/home/marko/dev/hub/platform/fleet-engineering.before-2026-12-22/plans/APP.md"]
        let old = "/Volumes/dev/hub/platform/fleet-engineering/plans/APP.md"
        let plan = Relocate.plan(missing: [old], in: context, using: disk)
        XCTAssertTrue(plan.moves.isEmpty)
        XCTAssertEqual(plan.undecided, [old: 2])
    }

    func testAFileWithTheSameNameInADifferentlyNamedFolderIsNotIt() {
        let disk = Disk()
        disk.remote = ["/home/marko/dev/other/notes/APP.md"]
        let old = "/Volumes/dev/hub/plans/APP.md"
        let plan = Relocate.plan(missing: [old], in: context, using: disk)
        XCTAssertEqual(plan.undecided, [old: 0])
    }

    /// The containers still list the old path; that must not count as having found it.
    func testTheOldPathInAContainerIsNotAnAnswer() {
        let disk = Disk()
        let old = "/Volumes/dev/hub/plans/APP.md"
        context.containers = [Container(name: "Plans", paths: [old])]
        XCTAssertEqual(Relocate.plan(missing: [old], in: context, using: disk).undecided, [old: 0])
    }

    func testTheQueryIsTheNameWithinItsFolder() {
        XCTAssertEqual(Relocate.query(for: "/a/b/plans/APP.md")?.path, "plans/APP.md")
        XCTAssertEqual(Relocate.query(for: "/APP.md")?.path, "APP.md")
    }

    func testRepointingMovesThePathInEveryContainerAndRemovingDropsItEverywhere() {
        let store = ContainerStore(preferences: FakePreferences())
        let a = store.createContainer(named: "A"), b = store.createContainer(named: "B")
        store.add([URL.file("/old/x.md"), URL.file("/keep.md")], to: a.id)
        store.add([URL.file("/old/x.md"), URL.file("/new/x.md")], to: b.id)

        XCTAssertEqual(store.repoint(["/old/x.md": "/new/x.md"]), 2)
        XCTAssertEqual(store.container(a.id)?.paths, ["/new/x.md", "/keep.md"])
        XCTAssertEqual(store.container(b.id)?.paths, ["/new/x.md"], "no duplicate where the new path was already listed")

        XCTAssertEqual(store.removeEverywhere(["/new/x.md"]), 2)
        XCTAssertEqual(store.container(a.id)?.paths, ["/keep.md"])
    }
}
