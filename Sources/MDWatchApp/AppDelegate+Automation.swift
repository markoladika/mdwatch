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
            router.open(text: query["path"] ?? "", from: query["source"] ?? "automation")
        case "new":
            newFile(in: query["dir"].map { URL(fileURLWithPath: $0, isDirectory: true) })
        case "select":
            sidebar.select(URL.file(query["path"] ?? ""))
        case "add":
            if let container = store.containers.first(where: { $0.name == query["container"] }) {
                sidebar.addNeighbours([URL.file(query["path"] ?? "")], to: container.id)
            }
        case "bind":
            if let container = store.containers.first(where: { $0.name == query["container"] }) {
                store.setBound(query["on"] != "false", folder: query["folder"] ?? "", to: container.id)
                sidebar.reload()
            }
        case "library":
            EventLog.emit("automation.library", [
                "id": id,
                "preview": previewURL?.path ?? "",
                "containers": store.containers.map { c in
                    ["name": c.name, "paths": c.paths, "folders": c.folders,
                     "neighbours": sidebar.neighbours(of: c.id).map(\.path)] as [String: Any]
                },
                "locations": locations.all.map { ["name": $0.name, "localRoot": $0.localRoot,
                                                  "remoteRoot": $0.remoteRoot ?? "", "sshHost": $0.sshHost ?? ""] },
            ])
        case "home":
            if let path = query["path"] { handleHome("open", path) } else { goHome() }
        case "clipboard":
            openFromClipboard()
        case "machines":
            // The panel, then what the user would paste into its box.
            if strip == .none { showMachines() }
            if let text = query["paste"] {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.machinesPanel.paste(text) }
            }
        case "drop":
            // What the web view reports when files are dropped on it.
            bridge.onFilesDropped?((query["paths"] ?? "").split(separator: "\n").map { URL.file(String($0)) })
        case "changes":
            if let pick = query["pick"].flatMap(Int.init), versions.indices.contains(pick) {
                presentChanges(against: versions[pick])
            } else {
                showChangesAction()
            }
        case "link":
            followLink(query["href"] ?? "")
        case "clicklink":
            bridge.automation("automationClickLink", query["part"] ?? "")
        case "back":
            goBack()
        case "forward":
            goForward()
        case "find":
            bridge.automation("automationFind", query["text"] ?? "")
        case "search":
            searchLibrary(query["text"] ?? "") { hits in
                EventLog.emit("automation.search", ["id": id, "hits": hits.map {
                    ["path": $0.url.path, "line": $0.line, "text": $0.text] as [String: Any] }])
            }
        case "findMoved":
            findMovedFiles()
        case "removeMissing":
            removeMissing(confirmed: true)
        case "settings":
            openSettings()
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
                state["preview"] = self.previewURL?.path ?? ""
                state["dirty"] = self.document.isDirty
                state["conflict"] = self.document.conflict != nil
                state["versions"] = self.versions.map { $0.origin.rawValue }
                state["canGoBack"] = self.history.canGoBack
                state["canGoForward"] = self.history.canGoForward
                state["longestStallMs"] = self.watchdog.takeLongestStallMs()
                EventLog.emit("automation.state", state)
            }
            bridge.automation("automationReport", id)
        case "monitor":
            monitor.diagnostics { timers, groups, push in
                EventLog.emit("automation.monitor", ["id": id, "timers": timers, "groups": groups, "push": push])
            }
        case "refresh":
            monitor.refresh()
        default:
            EventLog.emit("automation.refused", ["action": action])
        }
    }
}
