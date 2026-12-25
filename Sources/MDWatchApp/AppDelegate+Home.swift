import AppKit
import MDCore
import MDPlatform

// REQ-118 — the home screen: recent files, files changed while away, and the start actions.

extension AppDelegate {

    func handleHome(_ action: String, _ path: String) {
        switch action {
        case "open":         router.open(text: path, from: "home")
        case "openText":     router.open(text: path, from: "paste")
        case "addFiles":     _ = sidebar.addFiles()
        case "createFile":   sidebar.newFile(nil)
        case "newContainer": sidebar.newContainer()
        case "importAgents": sidebar.importAgentFolder()
        case "quickOpen":    showQuickOpen()                       // REQ-119
        default:             break
        }
    }

    /// Pushes the home screen its contents. Reads cached state only — never the disk.
    func refreshHome() {
        func entry(_ url: URL) -> [String: String] {
            let container = store.containers.first { $0.paths.contains(url.path) }
            return ["path": url.path,
                    "name": url.lastPathComponent,
                    "where": container?.name ?? url.deletingLastPathComponent().lastPathComponent]
        }
        // REQ-1513 — files an agent touched while they were not the open document.
        let changed = store.containers.flatMap(\.urls).filter { status.badge(for: $0) == .refreshed }
        let payload: [String: Any] = [
            "recent":  recents.urls.map(entry),
            "changed": changed.map(entry),
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return }
        editor.setHome(json)
    }
}
