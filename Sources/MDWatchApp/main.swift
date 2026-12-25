import AppKit
import MDCore
import MDPlatform

// The entry point. Everything else is wired in AppDelegate.

Diagnostics.install()
EventLog.emit("launch.start")
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
