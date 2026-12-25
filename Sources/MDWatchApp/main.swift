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
        // An isolated settings domain, so a test run never reads or changes the real library.
        if let suite = ProcessInfo.processInfo.environment["MDWATCH_DEFAULTS_SUITE"],
           let defaults = UserDefaults(suiteName: suite) {
            return PreferencesAdapter(defaults: defaults)
        }
        let p = PreferencesAdapter()
        p.migrateIfNeeded(from: "local.marko.mdwatch")
        return p
    }()
    private let dialogs = DialogAdapter()
    private let fileSystem = FileSystemAdapter()
    private let document = DocumentModel(fileSystem: FileSystemAdapter(),
                                         watcher: FileWatcherAdapter())
    private lazy var settings = Settings(
        preferences: prefs,
        defaultNotesFolder: FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/MDWatch", isDirectory: true))
    private lazy var store = ContainerStore(preferences: prefs)
    private lazy var volumes = VolumeReconnect(preferences: prefs)   // REQ-1760
    private lazy var recents = RecentFiles(preferences: prefs)       // REQ-118
    private lazy var quickOpen: QuickOpenPanel = {                    // REQ-119
        let p = QuickOpenPanel(store: store,
                               home: FileManager.default.homeDirectoryForCurrentUser,
                               exists: { FileManager.default.fileExists(atPath: $0.path) },
                               volumes: {
                                   // REQ-121 — every mounted volume is a candidate home
                                   // for a path written on another machine.
                                   (try? FileManager.default.contentsOfDirectory(
                                       at: URL(fileURLWithPath: "/Volumes"),
                                       includingPropertiesForKeys: nil,
                                       options: [.skipsHiddenFiles])) ?? []
                               })
        p.onOpen = { [weak self] url in self?.openFromAnywhere(url) }
        return p
    }()
    private lazy var bridge = EditorBridge(resourceURL: Bundle.main.resourceURL!)
    private lazy var editor = EditorViewController(bridge: bridge, document: document)
    private let agentPort: AgentPort = ClipboardAdapter()
    private var composeSheet: ComposeSheetController?
    private let status = FileStatus()
    private let libraryWatcher = MultiFileWatcherAdapter()
    private lazy var sidebar = SidebarViewController(store: store, dialogs: dialogs, status: status,
                                                    fileSystem: fileSystem, settings: settings)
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
            if self.document.currentURL == nil { self.refreshHome() }   // REQ-118
            self.startWatchingLibrary()
        }
        editor.onAgentContext = { [weak self] payload in self?.presentCompose(payload) }
        editor.onSendRequested = { [weak self] in self?.sendToAgent() }   // REQ-1614
        editor.onSaveRequested = { [weak self] in self?.document.save() } // REQ-123
        editor.onHomeAction = { [weak self] action, path in                // REQ-118
            self?.handleHome(action, path)
        }
        reconnectVolumesThenStart()          // REQ-1760
        refreshHome()                        // REQ-118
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
                                              quickOpen: #selector(showQuickOpen),
                                              goHome: #selector(goHome),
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

        watchdog.start()
        Automation.listen { [weak self] in self?.automate($0) }
        // One runloop turn later: the window is up and the main thread is free again.
        DispatchQueue.main.async { EventLog.emit("launch.ready", ["ms": EventLog.uptimeMs]) }
    }

    private let watchdog = MainThreadWatchdog()

    /// The automation door (see Automation.swift). Refused unless enabled at launch.
    private func automate(_ url: URL) {
        guard Automation.isEnabled, let (action, query) = Automation.parse(url) else {
            EventLog.emit("automation.refused", ["url": url.absoluteString])
            return
        }
        switch action {
        case "ping":
            EventLog.emit("automation.pong", ["id": query["id"] ?? ""])
        case "open":
            openFromAnywhere(URL(fileURLWithPath: query["path"] ?? ""))
        case "state":
            EventLog.emit("automation.state", [
                "id": query["id"] ?? "",
                "document": document.currentURL?.path ?? "",
                "dirty": document.isDirty,
                "longestStallMs": watchdog.takeLongestStallMs(),
            ])
        case "quit":
            NSApp.terminate(nil)
        default:
            EventLog.emit("automation.refused", ["action": action])
        }
    }

    private var appearanceObserver: NSKeyValueObservation?

    // REQ-1513 — watch every tracked file so changes are visible even when the file
    // is not the one on screen.
    /// REQ-1760 — bring back any network volume the library needs before deciding
    /// which files are missing, so a reconnect is not reported as a pile of red rows.
    private func reconnectVolumesThenStart() {
        let tracked = store.containers.flatMap(\.urls)
        let missing = volumes.missingVolumes(for: tracked)
        guard !missing.isEmpty else {
            volumes.remember(tracked)
            startWatchingLibrary()
            return
        }
        // Off the main thread: mounting a dead host blocks for the network timeout.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let restored = missing.filter { attempt in
                self.volumes.reconnect(attempt) { url in
                    NSWorkspace.shared.open(url)
                }
            }
            DispatchQueue.main.async {
                self.volumes.remember(tracked)
                self.sidebar.reload()
                self.startWatchingLibrary()
                let failed = missing.count - restored.count
                if failed > 0 {
                    self.dialogs.presentError("""
                        Could not reconnect \(failed == 1 ? "a drive" : "\(failed) drives") \
                        your files live on. Their rows are marked; they will reconnect \
                        when the drive is back.
                        """)
                }
            }
        }
    }

    private func startWatchingLibrary() {
        // REQ-1780 — watching opens a file descriptor on every tracked file, which is a
        // programmatic access and raises a TCC prompt for anything in Documents,
        // Downloads or Desktop. Skip those: the open document is watched separately
        // (REQ-201) and was granted when the user opened it, so the only thing lost is
        // the ↻ badge on a gated file the user is not currently looking at.
        let home = FileManager.default.homeDirectoryForCurrentUser
        let urls = store.containers.flatMap(\.urls)
            .filter { !ProtectedFolders.isGated($0, home: home) }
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
            EventLog.emit("open.done", ["path": document.currentURL?.path ?? "", "bytes": markdown.utf8.count])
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
        case .requestContent:
            toolbar.reflectSaveStatus(.saving)      // REQ-126
            // REQ-1740 — the save round trip. `document.save()` only ASKS; the text
            // lives in the web layer, so the request has to be forwarded or nothing
            // is ever written. This line was missing from 0.1.0, which meant neither
            // Cmd-S nor autosave reached disk.
            editor.requestContent()
        case .saved:
            EventLog.emit("save.done", ["path": document.currentURL?.path ?? ""])
            toolbar.reflectSaveStatus(.saved)       // REQ-126
        case .failed(let message):
            EventLog.emit("failed", ["message": message])
            toolbar.reflectSaveStatus(.failed)      // REQ-126
            dialogs.presentError(message)
        }
        updateTitle()
    }

    // MARK: - Navigation, guarded by REQ-110

    // MARK: - REQ-119 — quick open

    @objc func showQuickOpen() { quickOpen.present(over: window) }

    /// Opens a file whether or not it is already tracked. An untracked one is added
    /// first: a container is a list of paths, and a document open but absent from every
    /// container is a state the sidebar cannot represent (REQ-1622).
    private func openFromAnywhere(_ url: URL) {
        if !store.containers.contains(where: { $0.paths.contains(url.path) }) {
            let target = store.containers.first?.id ?? store.createContainer(named: "Opened").id
            _ = store.add([url], to: target)
            sidebar.reload()
        }
        sidebar.select(url)
        selectDocument(url)
    }

    // MARK: - REQ-118 — home screen

    private func handleHome(_ action: String, _ path: String) {
        switch action {
        case "open":
            let url = URL(fileURLWithPath: path)
            guard FileManager.default.fileExists(atPath: path) else {
                recents.forget(url)
                refreshHome()
                dialogs.presentError("That file is no longer there:\n\(path)")
                return
            }
            // Track it if it is not already, so the sidebar and the document agree.
            if !store.containers.contains(where: { $0.paths.contains(path) }) {
                let target = store.containers.first?.id ?? store.createContainer(named: "Recent").id
                _ = store.add([url], to: target)
                sidebar.reload()
            }
            sidebar.select(url)
            selectDocument(url)
        case "addFiles":     _ = sidebar.addFiles()
        case "createFile":   sidebar.newFile(nil)
        case "newContainer": sidebar.newContainer()
        case "importAgents": sidebar.importAgentFolder()
        case "quickOpen":    showQuickOpen()                       // REQ-119
        default:             break
        }
    }

    /// Pushes the home screen its contents. Called whenever no document is open.
    private func refreshHome() {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser

        // A file on a disconnected drive must NOT be pruned — it comes back with the
        // drive. Only forget paths that are genuinely reachable-and-absent (REQ-1780
        // keeps gated folders out of this, since probing them prompts).
        recents.prune { url in
            if ProtectedFolders.isGated(url, home: home) { return true }
            if let root = VolumePath.root(for: url), !fm.fileExists(atPath: root) { return true }
            return fm.fileExists(atPath: url.path)
        }

        func entry(_ url: URL) -> [String: String] {
            let container = store.containers.first { $0.paths.contains(url.path) }
            return ["path": url.path,
                    "name": url.lastPathComponent,
                    "where": container?.name ?? url.deletingLastPathComponent().lastPathComponent]
        }

        // REQ-1513 — files an agent touched while they were not the open document.
        let changed = store.containers.flatMap(\.urls)
            .filter { status.badge(for: $0) == .refreshed }
        let payload: [String: Any] = [
            "recent":  recents.urls.map(entry),
            "changed": changed.map(entry),
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return }
        editor.setHome(json)
    }

    private func selectDocument(_ url: URL?) {
        // REQ-130 — opening what is already open is a no-op.
        //
        // Several paths both set the sidebar selection AND call this: selecting a row
        // emits `onSelect`, which lands here, and the caller then calls it directly too.
        // Without this guard the document opens twice — and when it is dirty, the
        // unsaved-changes prompt appears twice, which reads as a hang.
        if let url, url == document.currentURL { return }
        guard confirmDiscard(for: .switchDocument) else {
            sidebar.reselect(previousSelection)
            return
        }
        previousSelection = url
        if let url {
            status.clearRefreshed(url)      // opening it IS the acknowledgement (REQ-1513)
            recents.record(url)             // REQ-118
            EventLog.emit("open.start", ["path": url.path])
            // REQ-131 — always attempt the open. The missing-file cache marks rows in
            // the sidebar; it must NEVER decide whether a file can be opened. One stale
            // sweep during a slow reconnect used to make a perfectly good file
            // unopenable until the app was restarted. The read is asynchronous now, so
            // a genuinely dead volume costs a timeout rather than a frozen window.
            document.open(url)
        } else {
            document.close()
            refreshHome()                   // REQ-118
        }
        startWatchingLibrary()              // containers may have changed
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
    func toggleAllContainers()       { sidebar.toggleAllContainers() }   // REQ-1770
    func showLegend()                { LegendPanel.show(over: window) }  // REQ-120

    /// REQ-128 — back to the home screen.
    ///
    /// Routed through `selectDocument(nil)` so the unsaved-changes guard (REQ-110) runs
    /// exactly as it does when switching files. Going home must not be a way to lose work.
    @objc func goHome() {
        selectDocument(nil)
        sidebar.clearSelection()
    }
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

Diagnostics.install()
EventLog.emit("launch.start")
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
