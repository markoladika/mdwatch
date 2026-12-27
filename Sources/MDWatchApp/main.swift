import AppKit
import MDCore
import MDPlatform
import MDUI

// The entry point. Everything else is wired in AppDelegate.

Diagnostics.install()
EventLog.emit("launch.start")
let app = NSApplication.shared
// Under test: no Dock icon, never in front (see Foreground).
app.setActivationPolicy(Foreground.isBackground ? .accessory : .regular)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
