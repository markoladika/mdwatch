import AppKit
import MDCore
import MDPlatform
import MDBridge
import MDUI

// REQ-701 step 1.7 — composition root. Wiring only.

final class AppDelegate: NSObject, NSApplicationDelegate {

    // REQ-1722 — the identifier changed at v0.1.0; carry the old domain's settings
    // once, before anything reads them, or every container appears to have vanished.
    private let prefs: PreferencesAdapter = {
        let p = PreferencesAdapter()
        p.migrateIfNeeded(from: "local.marko.mdwatch")
        return p
    }()
    private let dialogs = DialogAdapter()
    private let document = DocumentModel(fileSystem: FileSystemAdapter(),
                                         watcher: FileWatcherAdapter())
    private lazy var settings = Settings(preferences: prefs)
    private lazy var store = ContainerStore(preferences: prefs)
    private lazy var bridge = EditorBridge(resourceURL: Bundle.main.resourceURL!)
    private lazy var editor = EditorViewController(bridge: bridge, document: document)
    private let agentPort: AgentPort = ClipboardAdapter()
    private var composeSheet: ComposeSheetController?
    private let status = FileStatus()
    private let libraryWatcher = MultiFileWatcherAdapter()
    private lazy var sidebar = SidebarViewController(store: store, dialogs: dialogs, status: status)
    private lazy var toolbar = MainToolbar(actions: self, initialMode: settings.editorMode)
    private lazy var settingsWindow = SettingsWindowController(settings: settings)

    private var window: NSWindow!
    private var split: NSSplitViewController!
    private var sidebarItem: NSSplitViewItem!
    private var previousSelection: URL?

    // MARK: - REQ-405 — files handed over by Finder

    /// Double-clicked in Finder, dropped on the Dock icon, or `open -a MDWatch file.md`.
    ///
    /// The file is added to a container first, because MDWatch only opens what it tracks
    /// (REQ-104) — opening it transiently would show a document that vanishes on relaunch.
    /// It lands in the first container, or a new "Opened" one if the library is empty.
    /// Set when Finder hands over a file before the UI exists, drained once it does.
    private var pendingOpen: [URL] = []

    func application(_ sender: NSApplication, open urls: [URL]) {
        let supported = FileTypes.filter(urls)          // REQ-109, declared once
        guard !supported.isEmpty else { return }

        // Launching *by* opening a file calls this BEFORE applicationDidFinishLaunching,
        // so the window and the sidebar's outline do not exist yet. Queue and drain later.
        guard window != nil else {
            pendingOpen.append(contentsOf: supported)
            return
        }
        openNow(supported)
    }

    private func openNow(_ supported: [URL]) {
        guard let first = supported.first else { return }

        let target: UUID
        if let existing = store.containers.first?.id {
            target = existing
        } else {
            target = store.createContainer(named: "Opened").id
        }
        _ = store.add(supported, to: target)

        sidebar.reload()
        sidebar.select(first)
        selectDocument(first)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        document.onEvent = { [weak self] in self?.handle($0) }
        document.autosaveEnabled = settings.autosaveEnabled
        sidebar.onSelect = { [weak self] in self?.selectDocument($0) }
        // REQ-1622 — if the open file is no longer in any container, close it.
        sidebar.onLibraryChanged = { [weak self] in
            guard let self, let open = self.document.currentURL else { return }
            let stillListed = self.store.containers.contains { $0.paths.contains(open.path) }
            if !stillListed { self.document.close(); self.previousSelection = nil }
            self.startWatchingLibrary()
        }
        editor.onAgentContext = { [weak self] payload in self?.presentCompose(payload) }
        editor.onSendRequested = { [weak self] in self?.sendToAgent() }   // REQ-1614
        startWatchingLibrary()
        settings.onChange = { [weak self] in self?.applySettings() }

        split = NSSplitViewController()
        sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 180
        sidebarItem.maximumThickness = 360
        sidebarItem.canCollapse = true                       // REQ-1404
        split.addSplitViewItem(sidebarItem)
        split.addSplitViewItem(NSSplitViewItem(viewController: editor))

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 680),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.contentViewController = split
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("MDWatchMain")
        window.minSize = NSSize(width: 880, height: 560)      // DESIGN.md §5
        window.toolbar = toolbar.toolbar
        window.toolbarStyle = .unifiedCompact                 // REQ-1405
        window.titleVisibility = .hidden                      // REQ-1625 — ours is styled
        window.makeKeyAndOrderFront(nil)

        // REQ-405 — files Finder handed over before the UI existed.
        if !pendingOpen.isEmpty {
            let queued = pendingOpen
            pendingOpen = []
            openNow(queued)
        }

        NSApp.mainMenu = MainMenu.build(.init(addFiles: #selector(addFiles),
                                              save: #selector(saveDocument),
                                              newContainer: #selector(newContainer),
                                              toggleSidebar: #selector(toggleSidebarAction),
                                              settings: #selector(openSettingsAction),
                                              sendToAgent: #selector(sendToAgent),
                                              zoomIn: #selector(zoomInAction),
                                              zoomOut: #selector(zoomOutAction),
                                              zoomReset: #selector(zoomResetAction),
                                              target: self))
        appearanceObserver = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            guard let self, self.settings.theme == .system else { return }
            self.bridge.setTheme(.system, systemIsDark: self.systemIsDark)
        }

        // REQ-1516 — restore collapse AFTER the split view is on screen. Setting
        // isCollapsed before the hierarchy loads leaves the divider in a state the
        // toggle cannot recover, which looks exactly like the files having vanished.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.sidebarItem.isCollapsed = !self.settings.sidebarVisible
        }

        store.onLoadFailure = { [weak self] message in
            self?.dialogs.presentError(message)
        }

        applySettings()
        updateTitle()
        NSApp.activate(ignoringOtherApps: true)
    }

    private var appearanceObserver: NSKeyValueObservation?

    // REQ-1513 — watch every tracked file so changes are visible even when the file
    // is not the one on screen.
    private func startWatchingLibrary() {
        let urls = store.containers.flatMap(\.urls)
        libraryWatcher.watchAll(urls) { [weak self] url in
            guard let self else { return }
            // The open document reloads itself (REQ-204); badge the others.
            guard url != self.document.currentURL else { return }
            self.status.markRefreshed(url)
        }
    }

    // MARK: - Settings

    private func applySettings() {
        document.autosaveEnabled = settings.autosaveEnabled
        bridge.setTheme(settings.theme, systemIsDark: systemIsDark)
        bridge.setMode(settings.editorMode)   // was never pushed at launch
        bridge.setZoom(settings.zoom)         // REQ-1506
        bridge.setFitWidth(settings.fitWidth) // REQ-1509
        toolbar.reflectZoom(settings.zoom)
        toolbar.reflectTheme(isDark: settings.theme == .dark
                             || (settings.theme == .system && systemIsDark))
        applyAppearance()
    }

    private var systemIsDark: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    /// Native chrome follows the chosen theme too (REQ-1206).
    private func applyAppearance() {
        switch settings.theme {
        case .system: NSApp.appearance = nil
        case .light:  NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:   NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    // MARK: - Document events

    private func handle(_ event: DocumentEvent) {
        switch event {
        case .load(let markdown):
            editor.load(markdown)
        case .clear:
            editor.clear()
        case .reloadedFromDisk(let markdown, let discarded):
            editor.load(markdown)                            // REQ-204 — disk wins
            if discarded {
                dialogs.presentError("""
                    Reloaded — the file changed on disk.
                    Unsaved changes were discarded.
                    """)
            }
        case .dirtyChanged(let isDirty) where settings.autosaveEnabled && isDirty:
            document.save()                                  // REQ-911
        case .dirtyChanged(let isDirty):
            status.setDirty(document.currentURL, isDirty: isDirty)   // REQ-1512
        case .requestContent, .saved:
            break
        case .failed(let message):
            dialogs.presentError(message)
        }
        updateTitle()
    }

    // MARK: - Navigation, guarded by REQ-110

    private func selectDocument(_ url: URL?) {
        guard confirmDiscard(for: .switchDocument) else {
            sidebar.reselect(previousSelection)
            return
        }
        previousSelection = url
        if let url {
            status.clearRefreshed(url)      // opening it IS the acknowledgement (REQ-1513)
            // REQ-1720 — never attempt a read the sidebar already knows will fail.
            // String(contentsOf:) blocks for the mount timeout when the volume is gone,
            // and that block is on the main thread.
            if status.isMissing(url) {
                document.close()
                showUnavailable(url)
            } else {
                document.open(url)
            }
        } else {
            document.close()
        }
        startWatchingLibrary()              // containers may have changed
    }

    /// REQ-1720 — the file is tracked but unreachable. Say so without touching the disk,
    /// and leave the rest of the app usable: the row can still be removed, and other
    /// files still open. Previously the read blocked the main thread instead.
    private func showUnavailable(_ url: URL) {
        dialogs.presentError(
            """
            Cannot read this file:
            \(url.path)

            The file was moved or deleted, or the drive it lives on is not connected. \
            Right-click it in the sidebar to remove it from the list — that never \
            deletes anything from disk.
            """)
    }

    private func confirmDiscard(for intent: DiscardIntent) -> Bool {
        if document.canDiscard(for: intent) { return true }
        let name = document.currentURL?.lastPathComponent ?? "this document"
        switch DiscardPrompt.ask(fileName: name) {
        case .save:    document.save(); return true
        case .discard: return true
        case .cancel:  return false
        }
    }

    // MARK: - Send to Agent — REQ-1607, REQ-1608

    /// REQ-1607 — save first, then ask the web layer what changed. Dispatching before
    /// the write would describe content the agent cannot read on disk.
    @objc func sendToAgent() {
        guard document.currentURL != nil else { return }
        if document.isDirty { document.save() }
        editor.requestAgentContext()
    }

    private func presentCompose(_ context: AgentPayload) {
        guard let url = document.currentURL else { return }

        var payload = context
        payload.workingDirectory = workingDirectory(for: url)
        payload.file = url
        payload.savedAt = Date()
        payload.includeChanges = true            // REQ-1620 — on by default when present

        guard !payload.isEmpty else {            // REQ-1606
            dialogs.presentError("""
                Nothing to send.
                Select some text, or make a change to this file first.
                """)
            return
        }

        let sheet = ComposeSheetController(payload: payload, port: agentPort)
        composeSheet = sheet
        sheet.present(in: window)
    }

    /// The nearest enclosing repository root, else the file's own directory.
    private func workingDirectory(for url: URL) -> URL {
        var dir = url.deletingLastPathComponent()
        let fm = FileManager.default
        while dir.path != "/" {
            if fm.fileExists(atPath: dir.appendingPathComponent(".git").path) { return dir }
            dir = dir.deletingLastPathComponent()
        }
        return url.deletingLastPathComponent()
    }

    // MARK: - Menu actions

    @objc func addFiles()            { sidebar.addFiles() }
    @objc func saveDocument()        { document.save() }
    @objc func newContainer()        { sidebar.newContainer() }
    @objc func toggleSidebarAction() { toggleSidebar() }
    @objc func openSettingsAction()  { openSettings() }
    @objc func zoomInAction()        { zoomIn() }
    @objc func zoomOutAction()       { zoomOut() }
    @objc func zoomResetAction()     { zoomReset() }



    /// REQ-1621 — "MDWatch — STATUS.md — saved 11:22". Says WHEN, and who as far as
    /// we can tell: MDWatch cannot distinguish an agent from any other external writer,
    /// so it does not pretend to.
    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    /// REQ-1624 — long names get their middle removed, keeping the start and the
    /// extension, which are the parts that identify a file.
    private static func trimmed(_ name: String, to limit: Int) -> String {
        guard name.count > limit else { return name }
        let keep = (limit - 1) / 2
        return name.prefix(keep) + "…" + name.suffix(keep)
    }

    private func updateTitle() {
        guard let url = document.currentURL else {
            window?.title = "MDWatch"
            toolbar.reflectTitle(document: nil, detail: nil, isDirty: false)
            return
        }

        let name = Self.trimmed(url.lastPathComponent, to: 44)
        var detail: String?
        if let modified = document.lastModified {
            let time = Self.clock.string(from: modified)
            switch document.lastWriter {
            case .you:      detail = "saved \(time)"       // REQ-1621
            case .external: detail = "updated \(time)"
            case .unknown:  detail = time
            }
        }

        // The window title still carries it, for Mission Control and the Window menu.
        window?.title = "MDWatch — \(name)"
            + (detail.map { " — \($0)" } ?? "")
            + (document.isDirty ? " •" : "")

        toolbar.reflectTitle(document: name, detail: detail, isDirty: document.isDirty)
    }
}

// MARK: - Toolbar

extension AppDelegate: ToolbarActions {
    func toggleSidebar() {
        sidebarItem.animator().isCollapsed.toggle()
        settings.sidebarVisible = !sidebarItem.isCollapsed
    }

    func setEditorMode(_ mode: EditorMode) {
        settings.editorMode = mode
        bridge.setMode(mode)
    }

    // REQ-1506 / REQ-1510
    func zoomIn()    { settings.zoom += Settings.zoomStep }
    func zoomOut()   { settings.zoom -= Settings.zoomStep }
    func zoomReset() { settings.zoom = 1.0 }

    /// REQ-1518 — one click flips light <-> dark. Starting from System, it resolves
    /// what you are actually looking at and moves to the other one.
    func toggleTheme() {
        switch settings.theme {
        case .system: settings.theme = systemIsDark ? .light : .dark
        case .light:  settings.theme = .dark
        case .dark:   settings.theme = .light
        }
    }

    func openSettings() { settingsWindow.present() }
}

// MARK: - Window and app lifecycle — REQ-110

extension AppDelegate: NSWindowDelegate {
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        confirmDiscard(for: .closeWindow)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        confirmDiscard(for: .quit) ? .terminateNow : .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
