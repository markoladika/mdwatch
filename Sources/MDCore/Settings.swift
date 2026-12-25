import Foundation

// REQ-1413 — user-selectable theme.
// REQ-911 — opt-in autosave.
// REQ-1109 — the editor's current mode, remembered.

/// REQ-1413 — light and dark only for v0.1. Pastel and Contrast are designed
/// (DESIGN.md §11) but held back until the token layer lands with REQ-1201.
public enum Theme: String, CaseIterable, Codable {
    case system     // follow macOS
    case light
    case dark

    public var displayName: String {
        switch self {
        case .system: return "System"
        case .light:  return "Light"
        case .dark:   return "Dark"
        }
    }
}

public enum EditorMode: String, Codable {
    case preview    // WYSIWYG — the default (REQ-1108)
    case markdown   // source (REQ-1109)
}

public final class Settings {

    private enum Key {
        static let theme = "theme"
        static let autosave = "autosave"
        static let editorMode = "editorMode"
        static let sidebarVisible = "sidebarVisible"
        static let zoom = "zoom"
        static let fitWidth = "fitWidth"
        static let notesFolder = "notesFolder"   // REQ-112
        static let placement = "placement"
        static let bindNewContainers = "bindNewContainers"
    }

    private let prefs: PreferencesPort
    /// REQ-112 — supplied by the host. `MDCore` must not ask the system where home is
    /// (REQ-704); `check-boundaries.sh` fails the build if it does, which is how the
    /// first version of this was caught.
    private let defaultNotesFolder: URL
    public var onChange: (() -> Void)?

    public init(preferences: PreferencesPort, defaultNotesFolder: URL) {
        self.prefs = preferences
        self.defaultNotesFolder = defaultNotesFolder
    }

    public var theme: Theme {
        get { prefs.string(forKey: Key.theme).flatMap(Theme.init(rawValue:)) ?? .system }
        set { prefs.setString(newValue.rawValue, forKey: Key.theme); onChange?() }
    }

    /// REQ-911 — off by default. Manual `⌘S` is the differentiator (§10.3 G4).
    public var autosaveEnabled: Bool {
        get { prefs.string(forKey: Key.autosave) == "on" }
        set { prefs.setString(newValue ? "on" : "off", forKey: Key.autosave); onChange?() }
    }

    public var editorMode: EditorMode {
        get { prefs.string(forKey: Key.editorMode).flatMap(EditorMode.init(rawValue:)) ?? .preview }
        set { prefs.setString(newValue.rawValue, forKey: Key.editorMode); onChange?() }
    }

    /// REQ-1506 — document zoom. Clamped so text never becomes unusable.
    public var zoom: Double {
        get { Double(prefs.string(forKey: Key.zoom) ?? "") ?? 1.0 }
        set { prefs.setString(String(min(2.5, max(0.6, newValue))), forKey: Key.zoom); onChange?() }
    }

    public static let zoomStep = 0.1

    /// REQ-1509 — fill the window (default) vs a fixed reading column.
    ///
    /// Default flipped to ON 2026-07-25 at the operator's request, raised twice.
    /// The 68ch measure of REQ-1402 is better for reading long prose, but it reads as
    /// wasted space on a wide window and that expectation won. The reading column is
    /// still one click away in Settings.
    public var fitWidth: Bool {
        get { prefs.string(forKey: Key.fitWidth) != "off" }
        set { prefs.setString(newValue ? "on" : "off", forKey: Key.fitWidth); onChange?() }
    }

    /// REQ-1118 — panel state persists.
    /// REQ-112 — where **New File** writes. Defaults to `~/Documents/MDWatch`, created
    /// on first use; nothing touches disk until a file is actually made.
    ///
    /// Stored as a path rather than a security-scoped bookmark: MDWatch is unsandboxed,
    /// so a path is sufficient and stays readable to a human inspecting the plist.
    public var notesFolder: URL {
        get {
            if let stored = prefs.string(forKey: Key.notesFolder), !stored.isEmpty {
                return URL(fileURLWithPath: stored, isDirectory: true)
            }
            return defaultNotesFolder
        }
        set { prefs.setString(newValue.path, forKey: Key.notesFolder); onChange?() }
    }

    /// Where a file that is not tracked yet goes when it is opened.
    public var placement: PlacementPolicy {
        get { prefs.string(forKey: Key.placement).flatMap(PlacementPolicy.init(rawValue:)) ?? .containerPerFolder }
        set { prefs.setString(newValue.rawValue, forKey: Key.placement); onChange?() }
    }

    /// Whether a container made for a folder starts with "Always open files from this
    /// folder here" switched on.
    public var bindNewContainers: Bool {
        get { prefs.string(forKey: Key.bindNewContainers) != "off" }
        set { prefs.setString(newValue ? "on" : "off", forKey: Key.bindNewContainers); onChange?() }
    }

    public var sidebarVisible: Bool {
        get { prefs.string(forKey: Key.sidebarVisible) != "hidden" }
        set { prefs.setString(newValue ? "shown" : "hidden", forKey: Key.sidebarVisible) }
    }
}
