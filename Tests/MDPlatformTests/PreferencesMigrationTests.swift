import XCTest
@testable import MDPlatform

// REQ-1722 — a bundle-identifier change must not look like data loss.

final class PreferencesMigrationTests: XCTestCase {

    private var oldSuite = ""
    private var newSuite = ""
    private var old: UserDefaults!
    private var new: UserDefaults!

    override func setUp() {
        super.setUp()
        let tag = UUID().uuidString
        oldSuite = "test.mdwatch.old.\(tag)"
        newSuite = "test.mdwatch.new.\(tag)"
        old = UserDefaults(suiteName: oldSuite)
        new = UserDefaults(suiteName: newSuite)
    }

    override func tearDown() {
        UserDefaults.standard.removePersistentDomain(forName: oldSuite)
        UserDefaults.standard.removePersistentDomain(forName: newSuite)
        super.tearDown()
    }

    func testCarriesSettingsFromTheOldDomain() {
        old.set(#"[{"name":"Producting","paths":[]}]"#, forKey: "containers")
        old.set("dark", forKey: "theme")
        old.set("1.1", forKey: "zoom")

        PreferencesAdapter(defaults: new).migrateIfNeeded(from: oldSuite)

        XCTAssertEqual(new.string(forKey: "containers"), #"[{"name":"Producting","paths":[]}]"#)
        XCTAssertEqual(new.string(forKey: "theme"), "dark")
        XCTAssertEqual(new.string(forKey: "zoom"), "1.1")
    }

    /// Deliberately clearing containers later must not resurrect them on next launch.
    func testRunsOnlyOnce() {
        old.set("OLD", forKey: "containers")
        let p = PreferencesAdapter(defaults: new)

        p.migrateIfNeeded(from: oldSuite)
        XCTAssertEqual(new.string(forKey: "containers"), "OLD")

        new.removeObject(forKey: "containers")
        p.migrateIfNeeded(from: oldSuite)
        XCTAssertNil(new.string(forKey: "containers"), "a completed migration must not repeat")
    }

    /// The dangerous case: never overwrite a domain that already holds real settings.
    func testNeverOverwritesExistingData() {
        old.set("OLD", forKey: "containers")
        new.set("MINE", forKey: "containers")

        PreferencesAdapter(defaults: new).migrateIfNeeded(from: oldSuite)

        XCTAssertEqual(new.string(forKey: "containers"), "MINE")
    }

    func testMissingOldDomainIsHarmless() {
        PreferencesAdapter(defaults: new).migrateIfNeeded(from: "test.mdwatch.nonexistent")
        XCTAssertNil(new.string(forKey: "containers"))
    }

    /// Keys absent from the old domain must not be written as nil placeholders.
    func testSkipsKeysTheOldDomainLacks() {
        old.set("OLD", forKey: "containers")
        PreferencesAdapter(defaults: new).migrateIfNeeded(from: oldSuite)
        XCTAssertNil(new.object(forKey: "theme"))
    }
}
