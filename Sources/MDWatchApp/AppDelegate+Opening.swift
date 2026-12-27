import AppKit
import MDCore
import MDPlatform
import MDBridge
import MDUI

// Everything that brings a file into the window: what Finder and links hand over, where an
// opened file is placed, new files, and the Services menu. All of it goes through
// `router` (text -> file) and `show` (file -> container -> window).

extension AppDelegate {

    // MARK: - What the system hands over

    /// Double-clicked in Finder, dropped on the Dock icon, `open -a MDWatch file.md`, or a
    /// `mdwatch://` link clicked anywhere.
    func application(_ sender: NSApplication, open urls: [URL]) {
        // Launching BY opening something calls this before the window exists.
        guard window != nil else { pendingOpen.append(contentsOf: urls); return }
        openRequested = true
        for url in urls {
            if url.scheme == "mdwatch" { handleLink(url) }
            else if FileTypes.isSupported(url) { router.open(text: url.path, from: "finder") }   // REQ-109
        }
        Foreground.show(window)
    }

    /// `mdwatch://open?path=…&line=…` · `mdwatch://new?dir=…`
    private func handleLink(_ url: URL) {
        switch url.host {
        case "open":
            router.open(text: url.absoluteString, from: "link")
        case "new":
            let dir = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "dir" }?.value
            newFile(in: dir.map { URL(fileURLWithPath: $0, isDirectory: true) })
        case "automation":
            automate(url)                 // refused there unless enabled at launch
        default:
            EventLog.emit("open.refused", ["url": url.absoluteString])
        }
    }

    @objc func openFromClipboard() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            show(Banner(.info, "The clipboard has no text to open.", hideAfterMs: 4000), as: .none)
            return
        }
        router.open(text: text, from: "paste")
    }

    func nothingFound(_ text: String, _ tried: [String]) {
        pendingAnchor = nil
        let asked = text.count > 80 ? text.prefix(80) + "…" : Substring(text)
        let looked = tried.isEmpty ? "" : " Looked in: " + tried.prefix(5).joined(separator: " · ")
        show(Banner(.error, "No file found for \u{201C}\(asked)\u{201D}." + looked,
                    actions: [.init("dismiss", "OK"), .init("machines", "Look on Another Machine…", primary: true)]),
             as: .notFound(text))
    }

    /// File > Other Machines…
    @objc func showMachines() { machinesPanel.present(over: window) }

    // MARK: - Placing and showing

    /// A file is to be shown: decide its container (OpenPlacement), then open it.
    func show(_ resolution: Resolution) {
        let url = resolution.url
        let placement = OpenPlacement.decide(url, containers: store.containers, policy: settings.placement)
        var preview: URL?
        switch placement {
        case .tracked:
            break
        case .add(let id):
            _ = store.add([url], to: id)
        case .create(let name, let folder):
            let container = store.createContainer(named: name)
            _ = store.add([url], to: container.id)
            if let folder, settings.bindNewContainers { store.setBound(true, folder: folder, to: container.id) }
        case .preview:
            preview = url
        }
        EventLog.emit("open.placed", ["path": url.path, "as": "\(placement)".prefix { $0 != "(" }.description])

        previewURL = preview
        sidebar.showPreview(preview)
        if case .tracked = placement {} else if preview == nil { sidebar.reload() }   // the library changed

        pendingLine = resolution.line
        if url == document.currentURL, let line = resolution.line {
            pendingLine = nil
            editor.revealLine(line)       // already open: just go to the line
        }
        if url == document.currentURL, let anchor = pendingAnchor {
            pendingAnchor = nil
            bridge.revealAnchor(anchor)
        }
        selectDocument(url)
        sidebar.mark(url)
        Foreground.show(window)
    }

    // MARK: - New file — one keystroke, no prompt

    @objc func newFileAction() { newFile(in: nil) }

    /// Makes `Untitled.md` and opens it with the cursor in the text.
    ///
    /// Where: the folder asked for (Finder), else the folder of the file that is open,
    /// else the notes folder from Settings.
    func newFile(in asked: URL?) {
        let folder = asked ?? document.currentURL?.deletingLastPathComponent() ?? settings.notesFolder
        let home = document.currentURL.flatMap { open in store.containers.first { $0.paths.contains(open.path) }?.id }

        fs.run({ [fs] () throws -> URL in
            if asked != nil, !fs.exists(folder) { throw FileSystemError.unreadable("That folder does not exist:\n\(folder.path)") }
            try fs.createDirectory(at: folder)
            let url = NewFile.untitled(in: folder, exists: fs.exists)
            _ = try fs.write("", encoding: FileContents.utf8, to: url)
            return url
        }) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                self.show(Banner(.error, "Could not create a file in \(folder.lastPathComponent). \(DocumentFailureText.of(error))",
                                 actions: [.init("dismiss", "OK")]), as: .none)
                EventLog.emit("new.failed", ["dir": folder.path])
            case .success(let url):
                // A file the user just made is theirs: it is tracked, not previewed. It
                // joins the container of the file it was made beside, when there is one.
                if asked == nil, let home { _ = self.store.add([url], to: home) }
                else if case .preview(let under) = OpenPlacement.decide(url, containers: self.store.containers, policy: self.settings.placement) {
                    let target = under ?? self.store.containers.first?.id ?? self.store.createContainer(named: "Notes").id
                    _ = self.store.add([url], to: target)
                }
                EventLog.emit("new.created", ["path": url.path])
                self.focusWhenLoaded = true
                self.show(Resolution(url: url, via: "new"))
            }
        }
    }

    /// After a save: a file still called Untitled that now starts with a heading is
    /// offered that heading as its name.
    func offerNameForUntitled() {
        guard let url = document.currentURL, let text = document.synced?.text,
              let name = NewFile.suggestedName(for: url, text: text) else { return }
        show(Banner(.info, "Name this file \u{201C}\(name)\u{201D}?",
                    actions: [.init("dismiss", "Keep \(url.lastPathComponent)"), .init("rename", "Rename", primary: true)]),
             as: .nameOffer(url, name))
    }

    func renameOpenDocument(_ url: URL, to name: String) {
        guard let container = store.containers.first(where: { $0.paths.contains(url.path) }) else { return }
        sidebar.rename(url, to: name, in: container.id) { [weak self] destination in
            guard let self else { return }
            // The document is the same file under a new name: reopen it there.
            self.document.close()
            self.previousSelection = nil
            self.selectDocument(destination)
            self.sidebar.mark(destination)
            EventLog.emit("new.renamed", ["path": destination.path])
        }
    }

    // MARK: - Services menu

    /// Select a path in any app -> Services -> Open in MDWatch.
    @objc func openTextService(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        guard let text = pasteboard.string(forType: .string), !text.isEmpty else { return }
        router.open(text: text, from: "service")
        Foreground.activate()
    }

    /// Right-click a folder in Finder -> Services -> New Markdown File in MDWatch.
    @objc func newFileService(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] ?? []
        guard let folder = urls.first else { return }
        // A file was selected rather than a folder: make the new one beside it.
        newFile(in: folder.hasDirectoryPath ? folder : folder.deletingLastPathComponent())
        Foreground.activate()
    }
}

/// The words for a file error, where there is no document to attach them to.
enum DocumentFailureText {
    static func of(_ error: Error) -> String {
        switch error {
        case FileSystemError.timedOut:          return "The drive did not answer in time."
        case FileSystemError.busy:              return "The drive is not answering."
        case FileSystemError.unreadable(let m): return m
        case FileSystemError.remote(let m):     return m
        default:                                return error.localizedDescription
        }
    }
}
