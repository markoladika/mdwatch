import AppKit

// The one place the app comes to the front.
//
// Normally a window that is shown is brought forward and takes the keyboard. Under test
// (`MDWATCH_BACKGROUND=1`) it must do neither: the person at the Mac is working in
// another app, and a test window that jumps forward takes their keystrokes. There the
// window is still created and drawn — the web view needs that to run — but it stays
// behind everything and the app is never activated.

public enum Foreground {

    public static let isBackground = ProcessInfo.processInfo.environment["MDWATCH_BACKGROUND"] == "1"

    /// Shows `window` — in front, with the keyboard, unless running in the background.
    public static func show(_ window: NSWindow?) {
        guard let window else { return }
        if isBackground {
            window.level = .normal            // a floating panel would sit above the user's work
            window.orderBack(nil)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
    }

    /// Brings the app forward without showing any particular window.
    public static func activate() {
        if !isBackground { NSApp.activate(ignoringOtherApps: true) }
    }
}
