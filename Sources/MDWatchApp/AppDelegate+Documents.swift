import AppKit
import MDCore
import MDPlatform
import MDBridge
import MDUI

// Opening, leaving, and reacting to what the document and the library report.

extension AppDelegate {

    /// What the status strip is showing.
    enum Strip: Equatable {
        case none
        case cannotRead(URL)
        case conflict
        case saveFailed
    }

    func show(_ banner: Banner?, as strip: Strip) {
        self.strip = strip
        editor.setBanner(banner)
    }

    // MARK: - Document events

    func handle(_ event: DocumentEvent) {
        switch event {
        case .loading(let url):
            // Only say "opening" when it is slow enough to wonder about.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, self.document.currentURL == url, self.document.synced == nil,
                      self.strip == .none else { return }
                self.show(Banner(.progress, "Opening \(url.lastPathComponent)…"), as: .none)
            }

        case .load(let markdown):
            show(nil, as: .none)
            editor.load(markdown)
            EventLog.emit("open.done", ["path": document.currentURL?.path ?? "", "bytes": markdown.utf8.count])

        case .clear:
            show(nil, as: .none)
            editor.clear()

        case .reloadedFromDisk(let markdown):
            editor.load(markdown)                            // REQ-204 — nothing unsaved, disk wins
            show(Banner(.info, "Reloaded — the file changed on disk.", hideAfterMs: 3000), as: .none)
            EventLog.emit("doc.reloaded", ["path": document.currentURL?.path ?? ""])

        case .conflict(let conflict):
            editor.saveRejected()
            let text = conflict.reason == .changedBeforeSave
                ? "Not saved: \(conflict.url.lastPathComponent) changed on disk since you opened it."
                : "\(conflict.url.lastPathComponent) changed on disk while you have unsaved edits."
            show(Banner(.conflict, text,
                        actions: [.init("showDiff", "Show Diff"),
                                  .init("takeTheirs", "Take Theirs"),
                                  .init("keepMine", "Keep Mine", primary: true)],
                        theirs: conflict.theirs.text), as: .conflict)
            toolbar.reflectSaveStatus(.failed)
            EventLog.emit("doc.conflict", ["path": conflict.url.path,
                                           "reason": conflict.reason == .changedBeforeSave ? "beforeSave" : "whileEditing"])

        case .conflictCleared:
            show(nil, as: .none)

        case .dirtyChanged(let isDirty):
            status.setDirty(document.currentURL, isDirty: isDirty)   // REQ-1512
            if isDirty && settings.autosaveEnabled && document.conflict == nil {
                saver.save()                                          // REQ-911
            }

        case .requestContent:
            toolbar.reflectSaveStatus(.saving)      // REQ-126
            editor.requestContent()                 // REQ-1740 — the text lives in the web layer

        case .saved:
            EventLog.emit("save.done", ["path": document.currentURL?.path ?? ""])
            toolbar.reflectSaveStatus(.saved)
            editor.saveCommitted()
            if strip == .saveFailed { show(nil, as: .none) }

        case .failed(.cannotRead(let url, let why)):
            editor.clear()
            show(Banner(.error, "Cannot open \(url.lastPathComponent). \(why)",
                        actions: [.init("dismiss", "Close"), .init("retry", "Try Again", primary: true)]),
                 as: .cannotRead(url))
            EventLog.emit("open.failed", ["path": url.path, "why": why])

        case .failed(.cannotSave(let url, let why)):
            toolbar.reflectSaveStatus(.failed)
            editor.saveRejected()
            show(Banner(.error, "Could not save \(url.lastPathComponent). \(why)",
                        actions: [.init("dismiss", "OK")]), as: .saveFailed)
            EventLog.emit("save.failed", ["path": url.path, "why": why])
        }
        updateTitle()
    }

    /// A button on the status strip.
    func stripAction(_ action: String) {
        switch (action, strip) {
        case ("retry", .cannotRead(let url)):
            document.open(url)
        case ("dismiss", .cannotRead):
            document.close()
            previousSelection = nil
            sidebar.clearSelection()
            refreshHome()
        case ("dismiss", _):
            show(nil, as: .none)
        case ("takeTheirs", .conflict):
            document.takeTheirs()
        case ("keepMine", .conflict):
            // After a refused save, "mine" means: now write it.
            let saveNow = document.conflict?.reason == .changedBeforeSave
            document.keepMine()
            if saveNow { saver.save() }
        default:
            break
        }
        EventLog.emit("strip.action", ["action": action])
    }

    // MARK: - The library

    func startWatchingLibrary() {
        // REQ-1780 — never check a TCC-gated folder in the background: doing so raises a
        // Documents/Downloads/Desktop prompt. The open document was chosen by the user,
        // so it is always watched.
        let home = Paths.home
        var urls = store.containers.flatMap(\.urls).filter { !ProtectedFolders.isGated($0, home: home) }
        if let open = document.currentURL { urls.append(open) }
        monitor.watch(urls)
    }

    /// The monitor found files changed, or the set of missing files changed.
    func libraryChanged(_ changed: [URL], missing: Set<String>) {
        status.setMissing(missing)
        let now = Date()
        savedByUs = savedByUs.filter { now.timeIntervalSince($0.value) < 10 }
        for url in changed {
            if url == document.currentURL { document.diskChanged() }
            else if savedByUs[url.path] == nil { status.markRefreshed(url) }   // REQ-1513
        }
        EventLog.emit("library.changed", ["changed": changed.map(\.path), "missing": missing.count])
        if document.currentURL == nil { refreshHome() }
    }

    /// The user added, removed or renamed something in the sidebar.
    func libraryEdited() {
        // REQ-1622 — if the open file is no longer in any container, close it.
        if let open = document.currentURL,
           !store.containers.contains(where: { $0.paths.contains(open.path) }) {
            document.close()
            previousSelection = nil
        }
        if document.currentURL == nil { refreshHome() }
        startWatchingLibrary()
    }

    // MARK: - Opening

    /// Double-clicked in Finder, dropped on the Dock icon, or `open -a MDWatch file.md`.
    func application(_ sender: NSApplication, open urls: [URL]) {
        let supported = FileTypes.filter(urls)          // REQ-109
        guard !supported.isEmpty else { return }
        // Launching BY opening a file calls this before the window exists.
        guard window != nil else { pendingOpen.append(contentsOf: supported); return }
        openNow(supported)
    }

    func openNow(_ supported: [URL]) {
        guard let first = supported.first else { return }
        let target = store.containers.first?.id ?? store.createContainer(named: "Opened").id
        _ = store.add(supported, to: target)
        sidebar.reload()
        sidebar.select(first)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Opens a file whether or not it is already tracked. An untracked one is added
    /// first: a document open but absent from every container is a state the sidebar
    /// cannot represent (REQ-1622).
    func openFromAnywhere(_ url: URL) {
        if !store.containers.contains(where: { $0.paths.contains(url.path) }) {
            let target = store.containers.first?.id ?? store.createContainer(named: "Opened").id
            _ = store.add([url], to: target)
            sidebar.reload()
        }
        sidebar.select(url)
        selectDocument(url)
    }

    /// The one place a document is switched. Selecting a sidebar row lands here too.
    func selectDocument(_ url: URL?) {
        // REQ-130 — opening what is already open is a no-op.
        if let url, url == document.currentURL { return }
        if url == nil, document.currentURL == nil { return }
        guard !isLeaving else { return }
        isLeaving = true

        leaveDocument(then: { [weak self] in
            guard let self else { return }
            self.isLeaving = false
            self.previousSelection = url
            if let url {
                self.status.clearRefreshed(url)      // opening it IS the acknowledgement (REQ-1513)
                self.recents.record(url)             // REQ-118
                EventLog.emit("open.start", ["path": url.path])
                self.document.open(url)
            } else {
                self.document.close()
                self.sidebar.clearSelection()
                self.refreshHome()
            }
            self.startWatchingLibrary()
        }, cancelled: { [weak self] in
            guard let self else { return }
            self.isLeaving = false
            self.sidebar.reselect(self.previousSelection)
        })
    }

    // MARK: - Leaving a document — REQ-110

    /// Runs `proceed` when nothing would be lost by leaving the open document: at once
    /// when it is clean, after the save has landed when the user (or autosave) saves,
    /// never when they cancel or the save does not go through.
    func leaveDocument(then proceed: @escaping () -> Void, cancelled: @escaping () -> Void) {
        guard document.isDirty else { proceed(); return }

        let saveThenProceed = { [weak self] in
            guard let self else { return }
            let url = self.document.currentURL
            self.saver.save { outcome in
                if outcome == .saved {
                    if let url { self.savedByUs[url.path] = Date() }
                    proceed()
                } else {
                    cancelled()           // the strip says why; the document stays open
                }
            }
        }
        if settings.autosaveEnabled { saveThenProceed(); return }

        let name = document.currentURL?.lastPathComponent ?? "this document"
        switch DiscardPrompt.ask(fileName: name) {
        case .save:    saveThenProceed()
        case .discard: proceed()
        case .cancel:  cancelled()
        }
    }
}
