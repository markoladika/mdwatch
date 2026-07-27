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
}
