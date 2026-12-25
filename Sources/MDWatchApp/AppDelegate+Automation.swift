import AppKit
import MDCore
import MDUI

// The automation door (see Automation.swift). Each action calls what the menu item or
// button for it calls. Refused unless the app was launched with MDWATCH_AUTOMATION=1.

extension AppDelegate {

    func automate(_ url: URL) {
        guard Automation.isEnabled, let (action, query) = Automation.parse(url) else {
            EventLog.emit("automation.refused", ["url": url.absoluteString])
            return
        }
        let id = query["id"] ?? ""
        switch action {
        case "ping":
            EventLog.emit("automation.pong", ["id": id])
        case "open":
            openFromAnywhere(URL.file(query["path"] ?? ""))
        case "home":
            goHome()
        case "type":
            bridge.automation("automationType", query["text"] ?? "")
        case "save":
            saver.save { EventLog.emit("automation.saved", ["id": id, "outcome": "\($0)"]) }
        case "mode":
            setEditorMode(query["mode"] == "markdown" ? .markdown : .preview)
        case "set":
            if let autosave = query["autosave"] { settings.autosaveEnabled = (autosave == "on") }
        case "strip":
            stripAction(query["action"] ?? "")
        case "answer":
            // The choice for the next "Save changes?" prompt, which nothing can click.
            DiscardPrompt.scripted = DiscardPrompt.Choice(rawValue: query["choice"] ?? "")
        case "quit":
            NSApp.terminate(nil)
        case "close":
            window.performClose(nil)
        case "state":
            bridge.onAutomationReport = { [weak self] web in
                guard let self else { return }
                var state = web
                state["type"] = nil
                state["document"] = self.document.currentURL?.path ?? ""
                state["dirty"] = self.document.isDirty
                state["conflict"] = self.document.conflict != nil
                state["longestStallMs"] = self.watchdog.takeLongestStallMs()
                EventLog.emit("automation.state", state)
            }
            bridge.automation("automationReport", id)
        case "monitor":
            monitor.diagnostics { timers, groups in
                EventLog.emit("automation.monitor", ["id": id, "timers": timers, "groups": groups])
            }
        default:
            EventLog.emit("automation.refused", ["action": action])
        }
    }
}
