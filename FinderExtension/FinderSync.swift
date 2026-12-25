import Cocoa
import FinderSync

// Finder's right-click menu, on a folder or on the empty space inside one:
// "New Markdown File in MDWatch".
//
// It creates nothing itself — an extension is sandboxed and may not write where the user
// is looking. It hands MDWatch a `mdwatch://new?dir=…` link, the same one the `mdw`
// command and the toolbar button send, and the app makes the file.

final class FinderSync: FIFinderSync {

    override init() {
        super.init()
        // Everywhere: the menu item is useful in any folder.
        FIFinderSyncController.default().directoryURLs = [URL(fileURLWithPath: "/", isDirectory: true)]
    }

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        guard menuKind == .contextualMenuForContainer || menuKind == .contextualMenuForItems else { return nil }
        let menu = NSMenu(title: "")
        menu.addItem(withTitle: "New Markdown File in MDWatch", action: #selector(newFile(_:)), keyEquivalent: "")
        return menu
    }

    @objc func newFile(_ sender: Any?) {
        let controller = FIFinderSyncController.default()
        // A selected folder wins; otherwise the folder the window shows.
        let selected = controller.selectedItemURLs()?.first { $0.hasDirectoryPath }
        guard let folder = selected ?? controller.targetedURL() else { return }
        var link = URLComponents()
        link.scheme = "mdwatch"
        link.host = "new"
        link.queryItems = [URLQueryItem(name: "dir", value: folder.path)]
        if let url = link.url { NSWorkspace.shared.open(url) }
    }
}
