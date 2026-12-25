import AppKit
import MDCore
import MDUI

// Send to Agent — REQ-1607, REQ-1608.

extension AppDelegate {

    /// Save first, then ask the web layer what changed: dispatching before the write
    /// would describe content the agent cannot read on disk.
    @objc func sendToAgent() {
        guard document.currentURL != nil else { return }
        guard document.isDirty else { editor.requestAgentContext(); return }
        saver.save { [weak self] outcome in
            if outcome == .saved { self?.editor.requestAgentContext() }
        }
    }

    func presentCompose(_ context: AgentPayload) {
        guard let url = document.currentURL else { return }
        // The nearest enclosing repository root, else the file's own directory. Found by
        // asking the disk, so not on the main thread.
        fs.run({ [fs] () -> URL in
            var dir = url.deletingLastPathComponent()
            while dir.path != "/" {
                if fs.exists(dir.appendingPathComponent(".git")) { return dir }
                dir = dir.deletingLastPathComponent()
            }
            return url.deletingLastPathComponent()
        }) { [weak self] result in
            guard let self else { return }
            var payload = context
            payload.workingDirectory = (try? result.get()) ?? url.deletingLastPathComponent()
            payload.file = url
            payload.savedAt = Date()
            payload.includeChanges = true            // REQ-1620 — on by default when present

            guard !payload.isEmpty else {            // REQ-1606
                self.dialogs.presentError("Nothing to send.\nSelect some text, or make a change to this file first.")
                return
            }
            let sheet = ComposeSheetController(payload: payload, port: self.agentPort)
            self.composeSheet = sheet
            sheet.present(in: self.window)
        }
    }
}
