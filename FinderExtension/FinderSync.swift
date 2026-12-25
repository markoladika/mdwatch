import Cocoa
import FinderSync

// MDWatch in Finder: a toolbar button and right-click items.
//
//   toolbar button      New Markdown File Here · Open Selected in MDWatch
//   right-click a file  Open in MDWatch                      (Markdown files)
//   right-click a folder, or the empty space in one          New Markdown File in MDWatch
//
// How it is built follows Apple's guidance for this extension point:
//
// - It watches the user's own folders and mounted drives, not the whole disk. A Finder
//   extension that claims `/` competes with every other one and Apple calls that use
//   unsupported. The toolbar button works everywhere regardless — including iCloud Drive,
//   where right-click items from extensions do not appear at all.
// - It creates and opens nothing itself. An extension is sandboxed and may not write where
//   the user is looking, so it hands MDWatch a `mdwatch://` link — the same link the `mdw`
//   command sends — and the app does the work.
// - The toolbar button learns the front window's folder from Finder directly. The earlier
//   AppleScript button had to ask permission to control Finder; this needs none.

final class FinderSync: FIFinderSync {

    private static let markdown: Set<String> = ["md", "markdown", "mdown", "mkd"]

    override init() {
        super.init()
        watchUserFolders()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.watchUserFolders() }
        }
    }

    /// The real home folder (inside a sandbox `NSHomeDirectory()` is the container) and
    /// every mounted drive except the system's own.
    private func watchUserFolders() {
        var folders: Set<URL> = []
        if let entry = getpwuid(getuid()), let home = entry.pointee.pw_dir {
            folders.insert(URL(fileURLWithPath: String(cString: home), isDirectory: true))
        }
        let drives = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil,
                                                           options: [.skipHiddenVolumes]) ?? []
        for drive in drives where drive.path != "/" { folders.insert(drive) }
        FIFinderSyncController.default().directoryURLs = folders
    }

    // MARK: - Toolbar button

    override var toolbarItemName: String { "MDWatch" }
    override var toolbarItemToolTip: String { "New Markdown file here, or open the selected one in MDWatch" }
    override var toolbarItemImage: NSImage {
        NSImage(systemSymbolName: "doc.badge.plus", accessibilityDescription: "MDWatch")
            ?? NSImage(named: NSImage.multipleDocumentsName)!
    }

    // MARK: - Menus

    override func menu(for menuKind: FIMenuKind) -> NSMenu? {
        let menu = NSMenu(title: "")
        let controller = FIFinderSyncController.default()
        let selected = controller.selectedItemURLs() ?? []
        let documents = selected.filter { Self.markdown.contains($0.pathExtension.lowercased()) }

        switch menuKind {
        case .toolbarItemMenu:
            menu.addItem(withTitle: "New Markdown File Here", action: #selector(newFile(_:)), keyEquivalent: "")
            if !documents.isEmpty {
                menu.addItem(withTitle: documents.count == 1 ? "Open \u{201C}\(documents[0].lastPathComponent)\u{201D} in MDWatch"
                                                             : "Open \(documents.count) Files in MDWatch",
                             action: #selector(openSelected(_:)), keyEquivalent: "")
            }
        case .contextualMenuForItems:
            if !documents.isEmpty {
                menu.addItem(withTitle: "Open in MDWatch", action: #selector(openSelected(_:)), keyEquivalent: "")
            }
            if selected.contains(where: \.hasDirectoryPath) {
                menu.addItem(withTitle: "New Markdown File in MDWatch", action: #selector(newFile(_:)), keyEquivalent: "")
            }
        case .contextualMenuForContainer:
            menu.addItem(withTitle: "New Markdown File in MDWatch", action: #selector(newFile(_:)), keyEquivalent: "")
        default:
            return nil
        }
        return menu.items.isEmpty ? nil : menu
    }

    // MARK: - Actions

    /// In the selected folder when one is selected, else in the folder the window shows.
    @objc func newFile(_ sender: Any?) {
        let controller = FIFinderSyncController.default()
        let folder = controller.selectedItemURLs()?.first { $0.hasDirectoryPath } ?? controller.targetedURL()
        guard let folder else { return }
        send("new", [URLQueryItem(name: "dir", value: folder.path)])
    }

    @objc func openSelected(_ sender: Any?) {
        let selected = FIFinderSyncController.default().selectedItemURLs() ?? []
        for file in selected where Self.markdown.contains(file.pathExtension.lowercased()) {
            send("open", [URLQueryItem(name: "path", value: file.path)])
        }
    }

    private func send(_ action: String, _ query: [URLQueryItem]) {
        var link = URLComponents()
        link.scheme = "mdwatch"
        link.host = action
        link.queryItems = query
        if let url = link.url { NSWorkspace.shared.open(url) }
    }
}
