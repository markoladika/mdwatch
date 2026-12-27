import AppKit
import MDCore
import MDPlatform
import MDBridge
import MDUI

// REQ-701 — the composition root: builds the parts and connects them. What happens when
// a document event arrives is in AppDelegate+Documents; the home screen, send-to-agent
// and the automation door each have their own file.

final class AppDelegate: NSObject, NSApplicationDelegate {

    // MARK: - Parts

    let prefs: PreferencesAdapter = {
        // An isolated settings domain, so a test run never reads or changes the real library.
        if let suite = ProcessInfo.processInfo.environment["MDWATCH_DEFAULTS_SUITE"],
           let defaults = UserDefaults(suiteName: suite) {
            return PreferencesAdapter(defaults: defaults)
        }
        // REQ-1722 — the identifier changed at v0.1.0; carry the old domain's settings once.
        let p = PreferencesAdapter()
        p.migrateIfNeeded(from: "local.marko.mdwatch")
        return p
    }()
    let dialogs = DialogAdapter()
    let fs = FileSystemAdapter()
    lazy var document = DocumentModel(fileSystem: fs)
    lazy var saver = SaveCoordinator(document: document)
    lazy var monitor = LibraryMonitor(fileSystem: fs)
    lazy var settings = Settings(preferences: prefs,
                                 defaultNotesFolder: Paths.home.appendingPathComponent("Documents/MDWatch", isDirectory: true))
    lazy var store = ContainerStore(preferences: prefs)
    lazy var locations = LocationStore(preferences: prefs)
    lazy var volumes = VolumeReconnect(preferences: prefs)   // REQ-1760
    lazy var recents = RecentFiles(preferences: prefs)       // REQ-118
    let status = FileStatus()
    let agentPort: AgentPort = ClipboardAdapter()
    let watchdog = MainThreadWatchdog()
    /// The earlier texts of each file. A test run keeps its own, like its settings.
    let versionStore: VersionStorePort = {
        let suite = ProcessInfo.processInfo.environment["MDWATCH_DEFAULTS_SUITE"]
        return VersionStoreAdapter(directory: suite.map {
            URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent($0 + "-versions", isDirectory: true)
        } ?? Paths.applicationSupport.appendingPathComponent("versions", isDirectory: true))
    }()

    lazy var bridge = EditorBridge(resourceURL: Bundle.main.resourceURL!)
    lazy var editor = EditorViewController(bridge: bridge, document: document, saver: saver)
    lazy var sidebar = SidebarViewController(store: store, dialogs: dialogs, status: status,
                                             fileSystem: fs, settings: settings)
    lazy var toolbar = MainToolbar(actions: self, initialMode: settings.editorMode)
    lazy var settingsWindow = SettingsWindowController(settings: settings, locations: locations) { [fs] location, report in
        // Is the folder there, and by which way?
        let root = URL(fileURLWithPath: location.localRoot, isDirectory: true)
        fs.run(deadline: 8, { (fs.exists(root), fs.transportKey(for: root)) }) { result in
            guard case .success(let (found, way)) = result else { report("\(location.name): no answer within 8 seconds."); return }
            let how = way.hasPrefix("ssh:") ? "over ssh (\(way.dropFirst(4)))" : "through the mounted drive"
            report(found ? "\(location.name): reachable \(how)." : "\(location.name): not reachable \(how).")
        }
    }
    lazy var router = OpenRouter(fileSystem: fs, store: store, locations: locations)
    lazy var quickOpen: QuickOpenPanel = {                    // REQ-119
        let p = QuickOpenPanel(store: store) { [weak self] text, found in
            guard let self else { found(nil); return }
            self.router.resolve(text, completion: found)
        }
        p.onOpen = { [weak self] url, line in
            EventLog.emit("open.route", ["source": "quickopen", "text": url.path])
            self?.show(Resolution(url: url, line: line, via: "quick open"))
        }
        p.searchContents = { [weak self] query, found in self?.searchLibrary(query, completion: found) }
        return p
    }()
    lazy var machinesPanel: MachinesPanel = {
        let p = MachinesPanel()
        p.connect = { [weak self] target, done in self?.router.connect(to: target, completion: done) }
        p.machines = { [weak self] in self?.router.machines ?? [] }
        p.forget = { [weak self] in self?.router.forget($0) }
        p.lookFor = { [weak self] text, machine in self?.router.open(text: text, from: "machines", on: machine) }
        return p
    }()
    var composeSheet: ComposeSheetController?

    var window: NSWindow!
    private var split: NSSplitViewController!
    private var sidebarItem: NSSplitViewItem!
    private var appearanceObserver: NSKeyValueObservation?

    // MARK: - State the extensions share

    var previousSelection: URL?
    /// What the status strip is showing, so its buttons know what they act on.
    var strip: Strip = .none
    /// Files and links handed over by Finder before the window existed.
    var pendingOpen: [URL] = []
    /// Something has asked for a file to be opened since launch.
    var openRequested = false
    /// A file open without being in any container.
    var previewURL: URL?
    /// Something to say once the document being opened has loaded.
    var noticeAfterLoad: Banner?
    /// The line to show once the document being opened has loaded.
    var pendingLine: Int?
    /// Put the cursor in the document once it has loaded (a new file).
    var focusWhenLoaded = false
    /// Files this app wrote a moment ago; their change notice is our own.
    var savedByUs: [String: Date] = [:]
    /// The versions of the open file that have been seen here, newest first.
    var versions: [FileVersion] = []
    /// The heading to show once the document being opened has loaded.
    var pendingAnchor: String?
    var history = NavigationHistory()
    /// Set by Back/Forward for the one switch it causes: the history as it will be.
    var historyMove: NavigationHistory?
    /// True while a switch is waiting for a save to land. A second request in that time
    /// is dropped: several paths both select a row AND ask for the document, and asking
    /// twice would raise the unsaved-changes prompt twice.
    var isLeaving = false

    // MARK: - Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        fs.setLocations(locations.all)
        locations.onChange = { [weak self] in
            guard let self else { return }
            self.fs.setLocations(self.locations.all)
            self.startWatchingLibrary()
        }

        document.onEvent = { [weak self] in self?.handle($0) }
        monitor.onUpdate = { [weak self] changed, missing in self?.libraryChanged(changed, missing: missing) }
        sidebar.onSelect = { [weak self] in self?.selectDocument($0) }
        sidebar.gatedHome = Paths.home
        sidebar.onOpenUntracked = { [weak self] url in
            EventLog.emit("open.route", ["source": "sidebar", "text": url.path])
            self?.show(Resolution(url: url, via: "sidebar"))
        }
        router.show = { [weak self] in self?.show($0) }
        router.choose = { [weak self] text, _ in
            guard let self else { return }
            self.quickOpen.present(over: self.window, prefill: text)
        }
        router.notFound = { [weak self] text, tried in self?.nothingFound(text, tried) }
        router.looking = { [weak self] isLooking, text in
            guard let self, self.strip == .none else { return }
            let name = (PathInput.parse(text)?.components.last) ?? text
            self.show(isLooking ? Banner(.progress, "Looking for \(name)…") : nil, as: .none)
        }
        NSApp.servicesProvider = self
        sidebar.onLibraryChanged = { [weak self] in self?.libraryEdited() }
        editor.onAgentContext = { [weak self] payload in self?.presentCompose(payload) }
        editor.onSendRequested = { [weak self] in self?.sendToAgent() }      // REQ-1614
        editor.onSaveRequested = { [weak self] in self?.saver.save() }       // REQ-123
        editor.onHomeAction = { [weak self] action, path in self?.handleHome(action, path) }
        editor.onBannerAction = { [weak self] in self?.stripAction($0) }
        editor.onLink = { [weak self] in self?.followLink($0) }
        editor.onChangesAction = { [weak self] action, id in self?.changesAction(action, id) }
        editor.onCommand = { [weak self] in self?.perform(command: $0) }
        bridge.onFilesDropped = { [weak self] urls in
            // Dropped on the window: place and show each, in the order dropped, so the
            // last one is the one left on screen. These are real files handed over by the
            // system — there is nothing to search for, and searching each separately let
            // them finish in any order.
            for url in urls {
                EventLog.emit("open.route", ["source": "drop", "text": url.path])
                self?.show(Resolution(url: url, via: "drop"))
            }
        }
        settings.onChange = { [weak self] in self?.applySettings() }
        store.onLoadFailure = { [weak self] message in self?.dialogs.presentError(message) }

        buildWindow()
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
                                              newFile: #selector(newFileAction),
                                              openClipboard: #selector(openFromClipboard),
                                              findMoved: #selector(findMovedFiles),
                                              removeMissing: #selector(removeMissingFiles),
                                              machines: #selector(showMachines),
                                              reading: .init(find: #selector(findAction),
                                                             findNext: #selector(findNextAction),
                                                             findPrevious: #selector(findPreviousAction),
                                                             searchFiles: #selector(showQuickOpen),
                                                             showChanges: #selector(showChangesAction),
                                                             back: #selector(goBack),
                                                             forward: #selector(goForward)),
                                              target: self))
        appearanceObserver = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            guard let self, self.settings.theme == .system else { return }
            self.bridge.setTheme(.system, systemIsDark: self.systemIsDark)
        }

        applySettings()
        updateTitle()
        refreshHome()                        // REQ-118
        startWatchingLibrary()
        reconnectVolumes()                   // REQ-1760 — in the background
        restoreLastDocument()
        Foreground.activate()

        if Automation.isEnabled { watchdog.start() }   // a measuring tool for test runs, not for daily use
        Automation.listen { [weak self] in self?.automate($0) }
        // One runloop turn later: the window is up and the main thread is free again.
        DispatchQueue.main.async { [weak self] in
            EventLog.emit("launch.ready", ["ms": EventLog.uptimeMs])
            // The greyed files beside the tracked ones: listed at launch too, not only
            // after the library is edited — after a restart they were simply absent.
            self?.sidebar.refreshNeighbours()
        }
    }

    /// Coming to the front is when to look at what nothing reports on: a mounted drive
    /// whose server sends no notices, a machine whose connection dropped. No timer does it.
    func applicationDidBecomeActive(_ notification: Notification) {
        monitor.refresh()
        sidebar.refreshNeighbours()       // a file an agent made meanwhile shows up greyed
    }

    private func buildWindow() {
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
        Foreground.show(window)

        // REQ-1516 — restore collapse AFTER the split view is on screen. Setting it
        // before the hierarchy loads leaves the divider in a state the toggle cannot
        // recover, which looks exactly like the files having vanished.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.sidebarItem.isCollapsed = !self.settings.sidebarVisible
        }
    }

    /// Files Finder handed over at launch win; otherwise the file open last time.
    private func restoreLastDocument() {
        if !pendingOpen.isEmpty {
            let queued = pendingOpen
            pendingOpen = []
            application(NSApp, open: queued)
        } else if let last = store.lastSelected,
                  store.containers.contains(where: { $0.paths.contains(last.path) }) {
            // A moment later: the outline has its rows by then, and a link that started
            // the app has arrived — it comes after launch, and it wins over "last time".
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                guard let self, !self.openRequested, self.document.currentURL == nil else { return }
                self.sidebar.select(last)
            }
        }
    }

    /// REQ-1760 — bring back any network volume the library needs. Mounting a dead host
    /// blocks for the network timeout, so none of this runs on the main thread, and the
    /// window does not wait for it.
    private func reconnectVolumes() {
        let tracked = store.containers.flatMap(\.urls)
        fs.run(deadline: 30, { [volumes] () -> Int in
            let missing = volumes.missingVolumes(for: tracked)
            let restored = missing.filter { attempt in
                volumes.reconnect(attempt) { NSWorkspace.shared.open($0) }
            }
            volumes.remember(tracked)
            return missing.count - restored.count
        }) { [weak self] result in
            guard let self else { return }
            self.discoverLocations()
            let failed = (try? result.get()) ?? 0
            EventLog.emit("volumes.reconnected", ["failed": failed])
            if failed > 0 {
                self.show(Banner(.info, "Could not reconnect \(failed == 1 ? "a drive" : "\(failed) drives") your files live on. Their rows are marked.",
                                 hideAfterMs: 6000), as: .none)
            }
            // A file that could not be read before the drive was back gets another try.
            if case .cannotRead(let url) = self.strip { self.document.open(url) }
        }
    }

    /// A share this Mac has mounted becomes a Location with no setup: its mount URL, the
    /// ssh host that reaches the same machine, and the folder the share is on that machine.
    private func discoverLocations() {
        let mounts = volumes.sources
        let existing = locations.all
        fs.run(deadline: 15, { [fs] in LocationSeeder.discover(mounts: mounts, existing: existing, fileSystem: fs) }) { [weak self] result in
            guard let self, case .success(let found) = result, !found.isEmpty else { return }
            self.locations.replaceAll(self.locations.all + found)
            EventLog.emit("locations.discovered", ["names": found.map(\.name), "ssh": found.map { $0.sshHost ?? "" }])
        }
    }

    // MARK: - Settings

    func applySettings() {
        bridge.setTheme(settings.theme, systemIsDark: systemIsDark)
        bridge.setMode(settings.editorMode)
        bridge.setZoom(settings.zoom)         // REQ-1506
        bridge.setFitWidth(settings.fitWidth) // REQ-1509
        toolbar.reflectZoom(settings.zoom)
        toolbar.reflectTheme(isDark: settings.theme == .dark
                             || (settings.theme == .system && systemIsDark))
        // Native chrome follows the chosen theme too (REQ-1206).
        switch settings.theme {
        case .system: NSApp.appearance = nil
        case .light:  NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:   NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    private var systemIsDark: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    // MARK: - Menu actions

    @objc func addFiles()            { sidebar.addFiles() }
    @objc func saveDocument()        { saver.save() }
    @objc func newContainer()        { sidebar.newContainer() }
    @objc func showQuickOpen()       { quickOpen.present(over: window) }
    @objc func toggleSidebarAction() { toggleSidebar() }
    @objc func openSettingsAction()  { openSettings() }
    @objc func zoomInAction()        { zoomIn() }
    @objc func zoomOutAction()       { zoomOut() }
    @objc func zoomResetAction()     { zoomReset() }

    /// REQ-128 — back to the home screen, through the same guard as switching files.
    @objc func goHome() {
        selectDocument(nil)
    }

    // MARK: - Title — REQ-1621

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    /// REQ-1624 — long names get their middle removed, keeping the start and the extension.
    private static func trimmed(_ name: String, to limit: Int) -> String {
        guard name.count > limit else { return name }
        let keep = (limit - 1) / 2
        return name.prefix(keep) + "…" + name.suffix(keep)
    }

    func updateTitle() {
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
            case .you:      detail = "saved \(time)"
            case .external: detail = "updated \(time)"
            case .unknown:  detail = time
            }
        }
        // The window title still carries it, for Mission Control and the Window menu.
        window?.title = "MDWatch — \(name)" + (detail.map { " — \($0)" } ?? "") + (document.isDirty ? " •" : "")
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

    func zoomIn()    { settings.zoom += Settings.zoomStep }     // REQ-1506
    func zoomOut()   { settings.zoom -= Settings.zoomStep }
    func zoomReset() { settings.zoom = 1.0 }

    /// REQ-1518 — one click flips light <-> dark.
    func toggleTheme() {
        switch settings.theme {
        case .system: settings.theme = systemIsDark ? .light : .dark
        case .light:  settings.theme = .dark
        case .dark:   settings.theme = .light
        }
    }

    func openSettings()        { settingsWindow.present() }
    func toggleAllContainers() { sidebar.toggleAllContainers() }   // REQ-1770
    func showLegend()          { LegendPanel.show(over: window) }  // REQ-120
}

// MARK: - Window and app lifecycle — REQ-110

extension AppDelegate: NSWindowDelegate {

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        leaveDocumentNow { [weak self] in self?.window.close() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Unsaved work is saved, and the save has LANDED, before the process goes away.
        //
        // Not `.terminateLater`: while AppKit waits in that state the web view's answer
        // with the text never arrives (measured — the app sat there). So a quit that has
        // to save is cancelled, and asked for again once the bytes are on disk.
        leaveDocumentNow { NSApp.terminate(nil) } ? .terminateNow : .terminateCancel
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }

    /// True when it is fine to go right now; otherwise `proceed` runs once it is.
    private func leaveDocumentNow(_ proceed: @escaping () -> Void) -> Bool {
        var inline = false, returned = false
        leaveDocument(then: { [weak self] in
            // The user chose Discard: the edits are let go, so the second ask passes.
            self?.document.markClean()
            if returned { proceed() } else { inline = true }
        }, cancelled: {})
        returned = true
        return inline
    }
}
