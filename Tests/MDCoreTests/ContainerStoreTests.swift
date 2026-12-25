import XCTest
@testable import MDCore

// REQ-801 — containers and settings, against a fake PreferencesPort.

final class FakePreferences: PreferencesPort {
    var arrays: [String: [String]] = [:]
    var strings: [String: String?] = [:]

    func stringArray(forKey key: String) -> [String]? { arrays[key] }
    /// Counts writes, so a test can assert that a no-op really wrote nothing.
    var writes = 0
    func setStringArray(_ value: [String], forKey key: String) { arrays[key] = value; writes += 1 }
    func string(forKey key: String) -> String? { strings[key] ?? nil }
    func setString(_ value: String?, forKey key: String) { strings[key] = value }
}

final class ContainerStoreTests: XCTestCase {

    private func url(_ name: String) -> URL { URL(fileURLWithPath: "/tmp/\(name)") }

    // REQ-904 — survives a relaunch.
    func testContainersPersist() {
        let prefs = FakePreferences()
        let first = ContainerStore(preferences: prefs)
        let c = first.createContainer(named: "Specs")
        first.add([url("a.md")], to: c.id)

        let second = ContainerStore(preferences: prefs)
        XCTAssertTrue(second.containers.contains { $0.name == "Specs" && $0.paths == ["/tmp/a.md"] })
    }

    /// The v1 flat list must not vanish when containers arrive.
    func testLegacyFlatListIsMigrated() {
        let prefs = FakePreferences()
        prefs.arrays["trackedFiles"] = ["/tmp/old.md", "/tmp/older.md"]

        let store = ContainerStore(preferences: prefs)

        XCTAssertEqual(store.containers.count, 1)
        XCTAssertEqual(store.containers[0].paths, ["/tmp/old.md", "/tmp/older.md"])
    }

    func testNamesStayDistinguishable() {
        let store = ContainerStore(preferences: FakePreferences())
        store.createContainer(named: "Notes")
        store.createContainer(named: "Notes")
        store.createContainer(named: "Notes")
        XCTAssertEqual(store.containers.suffix(3).map(\.name), ["Notes", "Notes 2", "Notes 3"])
    }

    // REQ-109 — one allowlist, applied here too.
    func testAddRejectsUnsupportedTypes() {
        let store = ContainerStore(preferences: FakePreferences())
        let c = store.createContainer(named: "Mixed")
        let added = store.add([url("a.md"), url("b.png"), url("c.txt")], to: c.id)
        XCTAssertEqual(added, 2)
        XCTAssertEqual(store.container(c.id)?.paths, ["/tmp/a.md", "/tmp/c.txt"])
    }

    func testAddIgnoresDuplicates() {
        let store = ContainerStore(preferences: FakePreferences())
        let c = store.createContainer(named: "N")
        XCTAssertEqual(store.add([url("a.md")], to: c.id), 1)
        XCTAssertEqual(store.add([url("a.md")], to: c.id), 0)
    }

    /// The same file may sit in two containers (REQ-903).
    func testAFileMayBelongToTwoContainers() {
        let store = ContainerStore(preferences: FakePreferences())
        let a = store.createContainer(named: "A")
        let b = store.createContainer(named: "B")
        store.add([url("shared.md")], to: a.id)
        store.add([url("shared.md")], to: b.id)
        XCTAssertEqual(store.container(a.id)?.paths, ["/tmp/shared.md"])
        XCTAssertEqual(store.container(b.id)?.paths, ["/tmp/shared.md"])
    }

    // REQ-106 — never touches disk.
    func testRemoveAffectsOnlyTheContainer() {
        let store = ContainerStore(preferences: FakePreferences())
        let c = store.createContainer(named: "N")
        store.add([url("a.md"), url("b.md")], to: c.id)
        store.remove(url("a.md"), from: c.id)
        XCTAssertEqual(store.container(c.id)?.paths, ["/tmp/b.md"])
    }

    func testDeleteContainerLeavesOthersIntact() {
        let store = ContainerStore(preferences: FakePreferences())
        let a = store.createContainer(named: "A")
        let b = store.createContainer(named: "B")
        store.add([url("keep.md")], to: b.id)
        store.deleteContainer(a.id)
        XCTAssertFalse(store.containers.contains { $0.id == a.id })
        XCTAssertEqual(store.container(b.id)?.paths, ["/tmp/keep.md"])
    }

    func testRenameIgnoresBlankNames() {
        let store = ContainerStore(preferences: FakePreferences())
        let c = store.createContainer(named: "Keep")
        store.rename(c.id, to: "   ")
        XCTAssertEqual(store.container(c.id)?.name, "Keep")
    }

    // REQ-107
    func testLastSelectedRoundTrips() {
        let prefs = FakePreferences()
        let store = ContainerStore(preferences: prefs)
        store.lastSelected = url("a.md")
        XCTAssertEqual(ContainerStore(preferences: prefs).lastSelected, url("a.md"))
    }
}

final class SettingsTests: XCTestCase {

    // REQ-103 / §10.3 G4 — manual save is the default and the differentiator.
    func testDefaultsAreManualSaveSystemThemePreviewMode() {
        let settings = Settings(preferences: FakePreferences(), defaultNotesFolder: URL(fileURLWithPath: "/tmp/notes"))
        XCTAssertFalse(settings.autosaveEnabled)
        XCTAssertEqual(settings.theme, .system)
        XCTAssertEqual(settings.editorMode, .preview)
        XCTAssertTrue(settings.sidebarVisible)
    }

    func testSettingsPersistAndNotify() {
        let prefs = FakePreferences()
        let settings = Settings(preferences: prefs, defaultNotesFolder: URL(fileURLWithPath: "/tmp/notes"))
        var notified = 0
        settings.onChange = { notified += 1 }

        settings.theme = .dark
        settings.autosaveEnabled = true
        settings.editorMode = .markdown

        XCTAssertEqual(notified, 3)
        let reloaded = Settings(preferences: prefs, defaultNotesFolder: URL(fileURLWithPath: "/tmp/notes"))
        XCTAssertEqual(reloaded.theme, .dark)
        XCTAssertTrue(reloaded.autosaveEnabled)
        XCTAssertEqual(reloaded.editorMode, .markdown)
    }

    func testSidebarVisibilityPersists() {
        let prefs = FakePreferences()
        Settings(preferences: prefs, defaultNotesFolder: URL(fileURLWithPath: "/tmp/notes")).sidebarVisible = false
        XCTAssertFalse(Settings(preferences: prefs, defaultNotesFolder: URL(fileURLWithPath: "/tmp/notes")).sidebarVisible)
    }
}

final class FileTypesTests: XCTestCase {
    func testSupportedExtensionsAreCaseInsensitive() {
        XCTAssertTrue(FileTypes.isSupported(URL(fileURLWithPath: "/tmp/A.MD")))
        XCTAssertTrue(FileTypes.isSupported(URL(fileURLWithPath: "/tmp/a.Markdown")))
        XCTAssertFalse(FileTypes.isSupported(URL(fileURLWithPath: "/tmp/a.rtf")))
    }
}

extension ContainerStoreTests {

    /// REQ-1515 — the destructive fallback.
    ///
    /// Previously ANY decode failure fell through to "create an empty container and
    /// save it", silently replacing the user's library with nothing.
    func testUnreadableDataIsNeverOverwritten() {
        let prefs = FakePreferences()
        let corrupt = "{ this is not valid JSON"
        prefs.strings["containers"] = corrupt

        var reported: String?
        let store = ContainerStore(preferences: prefs)
        store.onLoadFailure = { reported = $0 }

        XCTAssertTrue(store.isReadOnlyAfterLoadFailure)
        XCTAssertTrue(store.containers.isEmpty)

        // Any mutation must be refused rather than persisted over the original.
        store.createContainer(named: "New")
        XCTAssertEqual(prefs.strings["containers"], corrupt,
                       "stored data must survive untouched after a load failure")
        _ = reported
    }

    /// The migration path must only fire when nothing is stored at all.
    func testMigrationOnlyRunsWhenNothingIsStored() {
        let prefs = FakePreferences()
        prefs.arrays["trackedFiles"] = ["/tmp/legacy.md"]
        prefs.strings["containers"] = #"[{"id":"11111111-1111-1111-1111-111111111111","name":"Mine","paths":["/tmp/kept.md"]}]"#

        let store = ContainerStore(preferences: prefs)

        XCTAssertEqual(store.containers.count, 1)
        XCTAssertEqual(store.containers[0].name, "Mine")
        XCTAssertEqual(store.containers[0].paths, ["/tmp/kept.md"],
                       "a readable store must not be replaced by the legacy list")
    }
}

extension ContainerStoreTests {

    // REQ-1617 — the folder label that tells same-named files apart.
    func testLocationIsTheParentFolder() {
        let store = ContainerStore(preferences: FakePreferences())
        let c = store.createContainer(named: "Agents")
        let file = URL(fileURLWithPath: "/repo/orchestration/agents/prod_llm/STATUS.md")
        store.add([file], to: c.id)
        XCTAssertEqual(store.locationLabel(for: file, in: c.id), "prod_llm")
    }

    /// Twenty agents, twenty STATUS.md — the parent folder is the identifier.
    func testSameNamedFilesGetDistinctLabels() {
        let store = ContainerStore(preferences: FakePreferences())
        let c = store.createContainer(named: "Agents")
        let a = URL(fileURLWithPath: "/repo/agents/prod_llm/STATUS.md")
        let b = URL(fileURLWithPath: "/repo/agents/prod_lead/STATUS.md")
        store.add([a, b], to: c.id)
        XCTAssertEqual(store.locationLabel(for: a, in: c.id), "prod_llm")
        XCTAssertEqual(store.locationLabel(for: b, in: c.id), "prod_lead")
    }

    /// When the parent is ALSO the same, walk up until the label is unique.
    func testLabelExtendsUpwardsWhenTheParentIsAmbiguous() {
        let store = ContainerStore(preferences: FakePreferences())
        let c = store.createContainer(named: "Both")
        let a = URL(fileURLWithPath: "/one/agents/lead/STATUS.md")
        let b = URL(fileURLWithPath: "/two/agents/lead/STATUS.md")
        store.add([a, b], to: c.id)
        XCTAssertEqual(store.locationLabel(for: a, in: c.id), "one/agents/lead")
        XCTAssertEqual(store.locationLabel(for: b, in: c.id), "two/agents/lead")
    }

    func testDifferentNamesJustShowTheirParent() {
        let store = ContainerStore(preferences: FakePreferences())
        let c = store.createContainer(named: "Mixed")
        let a = URL(fileURLWithPath: "/repo/docs/README.md")
        let b = URL(fileURLWithPath: "/repo/spec/DESIGN.md")
        store.add([a, b], to: c.id)
        XCTAssertEqual(store.locationLabel(for: a, in: c.id), "docs")
        XCTAssertEqual(store.locationLabel(for: b, in: c.id), "spec")
    }
}
