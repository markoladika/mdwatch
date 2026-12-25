import XCTest
@testable import MDCore

// REQ-1750 — a folder of agents becomes one container per agent.

final class FolderImportTests: XCTestCase {

    private func fs(_ tree: [String: [String]]) -> FakeFileSystem {
        let f = FakeFileSystem()
        for (dir, kids) in tree {
            f.dirs[URL(fileURLWithPath: dir)] = kids.map { URL(fileURLWithPath: $0) }
        }
        return f
    }

    func testOneContainerPerAgent() {
        let f = fs([
            "/o/agents": ["/o/agents/prod_lead", "/o/agents/prod_llm"],
            "/o/agents/prod_lead": ["/o/agents/prod_lead/STATUS.md", "/o/agents/prod_lead/AGENT.md"],
            "/o/agents/prod_llm":  ["/o/agents/prod_llm/STATUS.md"],
        ])
        let agents = FolderImport.scan(URL(fileURLWithPath: "/o/agents"), using: f)
        XCTAssertEqual(agents.map(\.name), ["prod_lead", "prod_llm"], "sorted by name")
        XCTAssertEqual(agents[0].files.count, 2)
    }

    /// Scaffolding is not an agent.
    func testSkipsTemplateFolders() {
        let f = fs([
            "/o/agents": ["/o/agents/_template", "/o/agents/prod_lead"],
            "/o/agents/_template": ["/o/agents/_template/AGENT.md"],
            "/o/agents/prod_lead": ["/o/agents/prod_lead/AGENT.md"],
        ])
        XCTAssertEqual(FolderImport.scan(URL(fileURLWithPath: "/o/agents"), using: f).map(\.name),
                       ["prod_lead"])
    }

    /// Non-Markdown is ignored, and a folder holding none is not an agent.
    func testIgnoresFoldersWithoutMarkdown() {
        let f = fs([
            "/o/agents": ["/o/agents/build", "/o/agents/prod_lead"],
            "/o/agents/build": ["/o/agents/build/out.bin", "/o/agents/build/log.txt.gz"],
            "/o/agents/prod_lead": ["/o/agents/prod_lead/AGENT.md"],
        ])
        XCTAssertEqual(FolderImport.scan(URL(fileURLWithPath: "/o/agents"), using: f).map(\.name),
                       ["prod_lead"])
    }

    /// Pointing at a single agent works as well as pointing at the parent.
    func testFallsBackToTheFolderItself() {
        let f = fs(["/o/agents/prod_lead": ["/o/agents/prod_lead/STATUS.md"]])
        let agents = FolderImport.scan(URL(fileURLWithPath: "/o/agents/prod_lead"), using: f)
        XCTAssertEqual(agents.map(\.name), ["prod_lead"])
        XCTAssertEqual(agents[0].files.count, 1)
    }

    func testEmptyFolderImportsNothing() {
        XCTAssertTrue(FolderImport.scan(URL(fileURLWithPath: "/o/empty"), using: fs([:])).isEmpty)
    }

    /// Re-importing must top up, never duplicate — agents gain files over time.
    func testReimportIsIdempotent() {
        let store = ContainerStore(preferences: FakePreferences())
        let a = AgentFolder(name: "prod_lead", files: [URL(fileURLWithPath: "/o/a/STATUS.md")])
        let first = store.importAgents([a])
        XCTAssertEqual(first.containers, 1)
        XCTAssertEqual(first.files, 1)

        let again = store.importAgents([a])
        XCTAssertEqual(again.containers, 0, "must reuse the existing container")
        XCTAssertEqual(again.files, 0, "must not re-add a path it already holds")
        XCTAssertEqual(store.containers.filter { $0.name == "prod_lead" }.count, 1)
    }

    func testReimportAddsNewFilesToTheSameContainer() {
        let store = ContainerStore(preferences: FakePreferences())
        store.importAgents([AgentFolder(name: "prod_lead",
                                        files: [URL(fileURLWithPath: "/o/a/STATUS.md")])])
        let grew = store.importAgents([AgentFolder(name: "prod_lead",
                                                   files: [URL(fileURLWithPath: "/o/a/STATUS.md"),
                                                           URL(fileURLWithPath: "/o/a/NEW.md")])])
        XCTAssertEqual(grew.containers, 0)
        XCTAssertEqual(grew.files, 1)
    }
}
