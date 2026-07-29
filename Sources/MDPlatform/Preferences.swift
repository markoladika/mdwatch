import Foundation
import MDCore

// REQ-704 — UserDefaults confined to this file.
//
// Was called directly from FileStore (main.swift:12). MDCore now sees only
// PreferencesPort, so Library is testable against a fake and the Tauri host can
// supply its own store (REQ-904 will likely outgrow UserDefaults anyway).

public struct PreferencesAdapter: PreferencesPort {

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func stringArray(forKey key: String) -> [String]? {
        defaults.stringArray(forKey: key)
    }

    public func setStringArray(_ value: [String], forKey key: String) {
        defaults.set(value, forKey: key)
    }

    public func string(forKey key: String) -> String? {
        defaults.string(forKey: key)
    }

    public func setString(_ value: String?, forKey key: String) {
        defaults.set(value, forKey: key)
    }

    // MARK: - REQ-1722 — carry settings across a bundle-identifier change

    /// Copies settings from a previous bundle identifier, once.
    ///
    /// `UserDefaults.standard` is keyed by bundle identifier, so renaming the bundle
    /// starts the app on an empty domain and every container silently disappears.
    /// That happened at v0.1.0, when the identifier became `app.mdwatch.MDWatch`.
    ///
    /// Only runs when this domain has no containers, so it can never overwrite live
    /// settings, and marks itself done so a later deliberate reset is not undone.
    public func migrateIfNeeded(from oldSuite: String,
                                keys: [String] = ["containers", "trackedFiles", "lastSelected",
                                                  "theme", "zoom", "editorMode", "sidebarVisible"]) {
        let flag = "didMigrateFrom.\(oldSuite)"
        guard !defaults.bool(forKey: flag) else { return }
        guard defaults.string(forKey: "containers") == nil else {
            defaults.set(true, forKey: flag)      // already has data; nothing to carry
            return
        }
        guard let old = UserDefaults(suiteName: oldSuite) else { return }

        var carried = 0
        for key in keys {
            guard let value = old.object(forKey: key) else { continue }
            defaults.set(value, forKey: key)
            carried += 1
        }
        defaults.set(true, forKey: flag)
        if carried > 0 {
            FileHandle.standardError.write(
                Data("MDWatch: carried \(carried) settings from \(oldSuite)\n".utf8))
        }
    }
}
