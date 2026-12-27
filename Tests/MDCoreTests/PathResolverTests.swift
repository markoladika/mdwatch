import XCTest
@testable import MDCore

// T4.1 second half: where the file is. A fake world of two machines; the logic is real.

private final class World: ResolveProbe {
    var local: Set<String> = []                  // files this Mac can see by path
    var remote: [String: [String]] = [:]         // location name -> remote paths on that machine
    var indexed: [String] = []                   // what Spotlight knows
    var asked: [String] = []

    func exists(_ url: URL) -> Bool { asked.append(url.path); return local.contains(url.path) }

    func find(_ fragment: String, in location: Location) -> [URL] {
        (remote[location.name] ?? [])
            .filter { $0.lowercased().contains(fragment.lowercased()) }
            .compactMap { location.localPath(forRemote: $0) }.map(URL.file)
    }

    func spotlight(named name: String) -> [URL] {
        indexed.filter { ($0 as NSString).lastPathComponent == name }.map(URL.file)
    }
}

final class PathResolverTests: XCTestCase {

    private let s20 = Location(name: "s20", localRoot: "/Volumes/dev", remoteRoot: "/home/marko/dev",
                               sshHost: "s20-raw", aliases: ["s20"])
    private var world: World!
    private var context: ResolveContext!

    override func setUp() {
        world = World()
        // What this Mac can see: its own files, and s20's through the location.
        world.local = ["/Users/marko/dev/mdwatch/PLAN.md",
                       "/Users/marko/dev/producting.ai/orchestration/CANON.md",
                       "/Users/marko/Documents/Notes/Ideas.md",
                       "/Volumes/dev/hub/platform/plans/APP.md",
                       "/Volumes/dev/producting.ai/orchestration/CANON.md",
                       "/Volumes/dev/fleet/orchestration/docs/STATE-MODEL.md"]
        world.remote["s20"] = ["/home/marko/dev/hub/platform/plans/APP.md",
                               "/home/marko/dev/producting.ai/orchestration/CANON.md",
                               "/home/marko/dev/fleet/orchestration/docs/STATE-MODEL.md",
                               "/home/marko/dev/archive/old/STATE-MODEL.md"]
        world.local.insert("/Volumes/dev/archive/old/STATE-MODEL.md")
        world.indexed = ["/Users/marko/Documents/Notes/Ideas.md"]

        let tracked = Container(name: "Agents", paths: ["/Volumes/dev/producting.ai/orchestration/CANON.md"])
        context = ResolveContext(home: URL(fileURLWithPath: "/Users/marko", isDirectory: true),
                                 locations: [s20],
                                 roots: [URL(fileURLWithPath: "/Users/marko/dev", isDirectory: true)],
                                 containers: [tracked])
    }

    private func resolve(_ text: String) -> ResolveOutcome {
        PathResolver.resolve(PathInput.parse(text)!, in: context, using: world)
    }

    private func assertOpens(_ text: String, _ path: String, line: Int? = nil,
                             file: StaticString = #filePath, lineNo: UInt = #line) {
        let outcome = resolve(text)
        XCTAssertEqual(outcome.certain?.url.path, path, "for: \(text) — got \(outcome.matches.map(\.url.path))", file: file, line: lineNo)
        XCTAssertEqual(outcome.certain?.line, line, file: file, line: lineNo)
    }

    func testEveryFormOpensTheRightFile() {
        assertOpens("/Users/marko/dev/mdwatch/PLAN.md", "/Users/marko/dev/mdwatch/PLAN.md")
        assertOpens("~/dev/mdwatch/PLAN.md", "/Users/marko/dev/mdwatch/PLAN.md")
        assertOpens("file:///Users/marko/dev/mdwatch/PLAN.md", "/Users/marko/dev/mdwatch/PLAN.md")
        assertOpens("`/Users/marko/dev/mdwatch/PLAN.md:42`", "/Users/marko/dev/mdwatch/PLAN.md", line: 42)
        assertOpens("\"/Users/marko/dev/mdwatch/PLAN.md\"#L7", "/Users/marko/dev/mdwatch/PLAN.md", line: 7)
        // as the other machine names it
        assertOpens("/home/marko/dev/hub/platform/plans/APP.md", "/Volumes/dev/hub/platform/plans/APP.md")
        assertOpens("s20:/home/marko/dev/hub/platform/plans/APP.md", "/Volumes/dev/hub/platform/plans/APP.md")
        assertOpens("s20-raw:~/dev/hub/platform/plans/APP.md", "/Volumes/dev/hub/platform/plans/APP.md")
        assertOpens("file://s20/home/marko/dev/hub/platform/plans/APP.md", "/Volumes/dev/hub/platform/plans/APP.md")
        assertOpens("mdwatch://open?path=/home/marko/dev/hub/platform/plans/APP.md&line=3", "/Volumes/dev/hub/platform/plans/APP.md", line: 3)
        // a fragment: found on the machine that has it
        assertOpens("hub/platform/plans/APP.md", "/Volumes/dev/hub/platform/plans/APP.md")
        assertOpens("[the app plan](platform/plans/APP.md)", "/Volumes/dev/hub/platform/plans/APP.md")
        assertOpens("mdwatch/PLAN.md", "/Users/marko/dev/mdwatch/PLAN.md")
        assertOpens("https://gitlab.com/group/mdwatch/-/blob/main/PLAN.md#L10", "/Users/marko/dev/mdwatch/PLAN.md", line: 10)
        // a bare name
        assertOpens("Ideas.md", "/Users/marko/Documents/Notes/Ideas.md")
        assertOpens("APP.md", "/Volumes/dev/hub/platform/plans/APP.md")
    }

    func testAHomePathThatExistsOnBothMachinesMeansThisMac() {
        world.local.insert("/Users/marko/dev/hub/platform/plans/APP.md")
        assertOpens("~/dev/hub/platform/plans/APP.md", "/Users/marko/dev/hub/platform/plans/APP.md")
    }

    func testNamingTheMachineOverridesThisMac() {
        assertOpens("s20:~/dev/producting.ai/orchestration/CANON.md", "/Volumes/dev/producting.ai/orchestration/CANON.md")
    }

    /// T4.3 — two files fit: both are offered, neither is chosen.
    func testSeveralMatchesAreAllOfferedAndNoneIsCertain() {
        let outcome = resolve("STATE-MODEL.md")
        XCTAssertEqual(Set(outcome.matches.map(\.url.path)),
                       ["/Volumes/dev/fleet/orchestration/docs/STATE-MODEL.md", "/Volumes/dev/archive/old/STATE-MODEL.md"])
        XCTAssertNil(outcome.certain)
    }

    func testMoreOfThePathMatchingBreaksTheTie() {
        assertOpens("docs/STATE-MODEL.md", "/Volumes/dev/fleet/orchestration/docs/STATE-MODEL.md")
    }

    func testATrackedFileIsFoundByAFewLetters() {
        XCTAssertEqual(resolve("canon").matches.first?.url.path, "/Volumes/dev/producting.ai/orchestration/CANON.md")
    }

    /// T4.3 — nothing fits: say where it looked.
    func testNothingFoundSaysWhatWasTried() {
        let outcome = resolve("nowhere/NOPE.md")
        XCTAssertTrue(outcome.matches.isEmpty)
        XCTAssertTrue(outcome.tried.contains("/Users/marko/dev/…"))
        XCTAssertTrue(outcome.tried.contains("Spotlight: NOPE.md"))
        XCTAssertTrue(outcome.tried.contains("s20: nowhere/NOPE.md"))
    }

    func testAnUnknownHostFindsNothingRatherThanGuessingAnotherMachine() {
        let outcome = resolve("hostinger:/home/marko/dev/hub/platform/plans/APP.md")
        XCTAssertTrue(outcome.matches.isEmpty)
    }

    /// T4.6 — locations are data: change one and the answer changes, with no code change.
    func testEditingALocationChangesTheAnswer() {
        context.locations = [Location(name: "s20", localRoot: "/Volumes/dev", remoteRoot: "/srv/work", sshHost: "s20-raw")]
        XCTAssertTrue(resolve("/home/marko/dev/hub/platform/plans/APP.md").matches.isEmpty)
        world.local.insert("/Volumes/dev/x/Y.md")
        assertOpens("/srv/work/x/Y.md", "/Volumes/dev/x/Y.md")
    }

    /// T5.4 — a path is only ever looked up. `..` cannot make the resolver touch anything else.
    func testDotDotIsJustAPathThatDoesNotExist() {
        let outcome = resolve("/Users/marko/dev/../../../etc/passwd")
        XCTAssertTrue(outcome.matches.isEmpty)
    }

    func testAFileThatIsNotMarkdownIsNeverAMatchEvenWhenItExists() {
        world.local.insert("/etc/hosts")
        world.local.insert("/Users/marko/dev/mdwatch/build.sh")
        XCTAssertTrue(resolve("/etc/hosts").matches.isEmpty)
        XCTAssertTrue(resolve("mdwatch://open?path=/Users/marko/dev/mdwatch/build.sh").matches.isEmpty)
    }

    /// The same path on two saved machines: both are offered, with the machine's name.
    func testAPathThatExistsOnTwoMachinesOffersBoth() {
        let box = Location.machine(named: "box", sshHost: "box", home: "/home/me")
        context.locations = [s20, box]
        world.local.insert("/ssh/box/home/marko/dev/hub/platform/plans/APP.md")
        let outcome = resolve("/home/marko/dev/hub/platform/plans/APP.md")
        XCTAssertEqual(outcome.matches.map(\.via).sorted(), ["box", "s20"])
        XCTAssertNil(outcome.certain)
        // naming the machine settles it
        XCTAssertEqual(resolve("box:/home/marko/dev/hub/platform/plans/APP.md").certain?.url.path,
                       "/ssh/box/home/marko/dev/hub/platform/plans/APP.md")
    }

    func testAnExactHitDoesNotGoOnToSearch() {
        _ = resolve("/Users/marko/dev/mdwatch/PLAN.md")
        XCTAssertEqual(world.asked, ["/Users/marko/dev/mdwatch/PLAN.md"])
    }
}
