import AppKit
import MDCore

// REQ-901/902/1105 — containers in the sidebar, as an outline.
// REQ-1119 — each row shows enough to tell containers apart.
// Transitional: REQ-1201 replaces this with the web-layer sidebar.

public final class SidebarViewController: NSViewController,
                                          NSOutlineViewDataSource, NSOutlineViewDelegate,
                                          NSMenuDelegate {

    private let store: ContainerStore
    private let dialogs: DialogPort
    private let fileSystem: FileSystemPort
    private let settings: Settings
    private let status: FileStatus
    private var outline: NSOutlineView!

    public var onSelect: ((URL?) -> Void)?
    /// Containers or their contents changed — the host may need to react.
    public var onLibraryChanged: (() -> Void)?

    public init(store: ContainerStore, dialogs: DialogPort, status: FileStatus,
                fileSystem: FileSystemPort, settings: Settings) {
        self.store = store
        self.dialogs = dialogs
        self.status = status
        self.fileSystem = fileSystem
        self.settings = settings
        super.init(nibName: nil, bundle: nil)
        status.onChange = { [weak self] in self?.refreshBadges() }
    }

    /// REQ-1512/1513 — repaint rows without disturbing selection or expansion.
    public func refreshBadges() {
        guard let outline else { return }
        let rows = IndexSet(integersIn: 0..<outline.numberOfRows)
        outline.reloadData(forRowIndexes: rows,
                           columnIndexes: IndexSet(integer: 0))
    }

    /// REQ-1720 — recheck which tracked files are readable, off the main thread.
    ///
    /// `fileExists` can block for a mount's timeout when a volume has gone away, so it
    /// must never run while drawing. One sweep at a time: `sweeping` drops overlapping
    /// requests rather than queueing a stat storm behind an unreachable disk.
    private var sweeping = false
    /// When the in-flight sweep started, so a hung one cannot block every later sweep.
    private var sweepStarted: Date?

    public func refreshExistence() {
        // REQ-131 — a sweep that blocks on a stale mount used to leave `sweeping` true
        // forever, so the missing-file cache never updated again and stale marks
        // persisted until the app was restarted. After 30 seconds, assume the previous
        // one is wedged and start another; the stale one's result is discarded on
        // arrival because it no longer owns the flag.
        if sweeping, let started = sweepStarted, Date().timeIntervalSince(started) < 30 { return }
        sweeping = true
        sweepStarted = Date()
        let generation = sweepStarted!
        let all = store.containers.flatMap(\.paths)
        // REQ-1780 — never probe a TCC-gated folder in the background. Doing so raises a
        // Documents/Downloads/Desktop prompt on every launch, and because the app is
        // ad-hoc signed the answer does not persist across builds. A file the user picked
        // or dragged in is already granted; its absence is discovered when it is opened,
        // which is user-initiated and prompts nothing.
        let home = FileManager.default.homeDirectoryForCurrentUser
        let paths = all.filter { !ProtectedFolders.isGated(URL(fileURLWithPath: $0), home: home) }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let fm = FileManager.default
            let gone = Set(paths.filter { !fm.fileExists(atPath: $0) })
            // REQ-1761 — classified in the same sweep. A path under /Volumes counts as
            // remote even when unreachable, so a disconnected drive still reads as a
            // drive rather than as a deleted file.
            // Classification is path arithmetic, so it is safe for every path,
            // gated or not — it never touches the filesystem.
            let remote = Set(all.filter {
                VolumePath.isOnAVolume(URL(fileURLWithPath: $0))
            })
            DispatchQueue.main.async {
                guard let self else { return }
                // A sweep that was superseded must not publish its stale answer.
                guard self.sweepStarted == generation else { return }
                self.sweeping = false
                self.status.setMissing(gone)   // no-ops when unchanged
                self.status.setRemote(remote)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    public override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 600))

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false

        outline = NSOutlineView()
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
        column.width = 220
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.rowSizeStyle = .small
        outline.indentationPerLevel = 14
        outline.floatsGroupRows = false
        outline.backgroundColor = .clear
        outline.dataSource = self
        outline.delegate = self
        outline.registerForDraggedTypes([.fileURL])
        // REQ-116 — double-click a file name to rename it. Single click still opens,
        // so this adds a gesture without taking one away.
        outline.target = self
        outline.doubleAction = #selector(rowDoubleClicked)
        outline.menu = { let m = NSMenu(); m.delegate = self; return m }()
        scroll.documentView = outline

        // REQ-1405 — compact chrome, not a toolbar strip.
        let addContainer = NSButton(title: "+ Container",
                                    target: self, action: #selector(newContainer))
        addContainer.bezelStyle = .inline
        addContainer.controlSize = .small
        addContainer.font = .systemFont(ofSize: 11)
        addContainer.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(scroll)
        container.addSubview(addContainer)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: container.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: addContainer.topAnchor, constant: -2),
            addContainer.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 8),
            addContainer.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -6),
        ])

        view = container
    }

    public override func viewDidAppear() {
        super.viewDidAppear()
        store.containers.forEach { outline.expandItem(node(for: $0)) }
        if let last = store.lastSelected { select(last) }
    }

    // MARK: - Model helpers

    /// Files are wrapped so identity is stable per (container, path).
    final class FileNode: NSObject {
        let url: URL
        let containerID: UUID
        init(url: URL, containerID: UUID) { self.url = url; self.containerID = containerID }
        override var hash: Int { url.path.hashValue ^ containerID.hashValue }
        override func isEqual(_ object: Any?) -> Bool {
            guard let other = object as? FileNode else { return false }
            return other.url == url && other.containerID == containerID
        }
    }

    /// REQ-1622 — containers must be REFERENCE types in the outline.
    ///
    /// `Container` is a struct. Handing structs to NSOutlineView boxes each one in a
    /// fresh `_SwiftValue`, and without `Hashable` those boxes compare by reference —
    /// so every reload produced "new" items. Expansion, selection and `row(forItem:)`
    /// all broke after a structural change such as deleting a container.
    final class ContainerNode: NSObject {
        let id: UUID
        init(id: UUID) { self.id = id }
        override var hash: Int { id.hashValue }
        override func isEqual(_ object: Any?) -> Bool { (object as? ContainerNode)?.id == id }
    }

    /// REQ-1508 — the always-present "+ Add File" row at the end of every container,
    /// so the action is visible rather than hidden behind a right-click.
    final class AddFileNode: NSObject {
        let containerID: UUID
        init(containerID: UUID) { self.containerID = containerID }
        override var hash: Int { containerID.hashValue &* 31 }
        override func isEqual(_ object: Any?) -> Bool {
            (object as? AddFileNode)?.containerID == containerID
        }
    }

    /// REQ-116 — the "+ Create File" row. Distinct from AddFileNode so the outline can
    /// tell the two actions apart; they sit together at the end of every container.
    final class CreateFileNode: NSObject {
        let containerID: UUID
        init(containerID: UUID) { self.containerID = containerID }
        override var hash: Int { containerID.hashValue &* 37 }
        override func isEqual(_ object: Any?) -> Bool {
            (object as? CreateFileNode)?.containerID == containerID
        }
    }

    private var createNodeCache: [UUID: CreateFileNode] = [:]

    private func createNode(for container: Container) -> CreateFileNode {
        if let cached = createNodeCache[container.id] { return cached }
        let node = CreateFileNode(containerID: container.id)
        createNodeCache[container.id] = node
        return node
    }

    private var nodeCache: [FileNode] = []
    private var addNodeCache: [UUID: AddFileNode] = [:]
    private var containerNodeCache: [UUID: ContainerNode] = [:]

    /// One node per container id, for the life of the view.
    private func node(for container: Container) -> ContainerNode {
        if let cached = containerNodeCache[container.id] { return cached }
        let node = ContainerNode(id: container.id)
        containerNodeCache[container.id] = node
        return node
    }

    private func container(for node: ContainerNode) -> Container? { store.container(node.id) }

    private func addNode(for container: Container) -> AddFileNode {
        if let cached = addNodeCache[container.id] { return cached }
        let node = AddFileNode(containerID: container.id)
        addNodeCache[container.id] = node
        return node
    }

    private func nodes(for container: Container) -> [FileNode] {
        container.urls.map { url in
            let node = FileNode(url: url, containerID: container.id)
            if let cached = nodeCache.first(where: { $0 == node }) { return cached }
            nodeCache.append(node)
            return node
        }
    }

    public func reload() {
        // The view may not exist yet: `application(_:open:)` can fire before
        // `applicationDidFinishLaunching`, and `outline` is implicitly unwrapped.
        guard outline != nil else { return }
        let expanded = Set(store.containers.map { node(for: $0) }
                            .filter { outline.isItemExpanded($0) }
                            .map(\.id))
        // Drop caches for containers that no longer exist.
        let live = Set(store.containers.map(\.id))
        containerNodeCache = containerNodeCache.filter { live.contains($0.key) }
        addNodeCache = addNodeCache.filter { live.contains($0.key) }
        createNodeCache = createNodeCache.filter { live.contains($0.key) }
        nodeCache.removeAll { !live.contains($0.containerID) }

        outline.reloadData()
        for c in store.containers where expanded.contains(c.id) || expanded.isEmpty {
            outline.expandItem(node(for: c))
        }
        refreshExistence()   // REQ-1720 — off the main thread; rows repaint when it lands
        onLibraryChanged?()
    }

    public func select(_ url: URL) {
        guard outline != nil else { return }
        for c in store.containers where c.paths.contains(url.path) {
            outline.expandItem(node(for: c))
            if let node = nodes(for: c).first(where: { $0.url == url }) {
                let row = outline.row(forItem: node)
                if row >= 0 {
                    outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                }
            }
            return
        }
    }

    /// Puts the selection back without emitting `onSelect` — used when REQ-110 is cancelled.
    public func reselect(_ url: URL?) {
        guard let url else { return }
        select(url)
    }

    /// REQ-128 — clear the selection without emitting `onSelect`.
    ///
    /// Going home closes the document itself; if this emitted, the host would be told to
    /// close a document it has already closed, and the guard would run twice.
    public func clearSelection() {
        outline?.deselectAll(nil)
    }

    // MARK: - Outline data

    public func outlineView(_ v: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? ContainerNode else { return store.containers.count }
        guard let container = container(for: node) else { return 0 }
        return container.paths.count + 2        // + "Add File" (REQ-1508) and "Create File" (REQ-116)
    }

    public func outlineView(_ v: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let parent = item as? ContainerNode else { return node(for: store.containers[index]) }
        guard let container = container(for: parent) else { return AddFileNode(containerID: parent.id) }
        let files = nodes(for: container)
        if index < files.count { return files[index] }
        return index == files.count ? createNode(for: container) : addNode(for: container)
    }

    public func outlineView(_ v: NSOutlineView, isItemExpandable item: Any) -> Bool {
        item is ContainerNode
    }

    public func outlineView(_ v: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
        let cell = NSTableCellView()

        // REQ-1624 — one line, always. Two labels so the folder gives up its width
        // before the filename does, and neither ever wraps to a second row.
        let name = label(size: 12, truncation: .byTruncatingMiddle)
        let location = label(size: 11, truncation: .byTruncatingTail)
        location.textColor = .tertiaryLabelColor

        // The filename must survive; the folder is a hint and shrinks first.
        name.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        name.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        location.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        cell.addSubview(name)
        cell.addSubview(location)
        cell.textField = name

        NSLayoutConstraint.activate([
            name.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            name.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            location.leadingAnchor.constraint(equalTo: name.trailingAnchor, constant: 6),
            location.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -4),
            location.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            location.firstBaselineAnchor.constraint(equalTo: name.firstBaselineAnchor),
        ])

        if let node = item as? ContainerNode, let container = self.container(for: node) {
            name.stringValue = container.name.uppercased()
            name.font = .systemFont(ofSize: 10, weight: .semibold)
            name.textColor = .secondaryLabelColor
            name.toolTip = container.name
            location.stringValue = ""

        } else if let node = item as? CreateFileNode {
            _ = node
            name.stringValue = "+ Create File"
            name.textColor = .tertiaryLabelColor
            name.toolTip = "Make a new Markdown file in \(settings.notesFolder.path)"
            location.stringValue = ""

        } else if let node = item as? AddFileNode {
            _ = node
            name.stringValue = "+ Add File"
            name.textColor = .tertiaryLabelColor
            location.stringValue = ""

        } else if let node = item as? FileNode {
            // REQ-1720 — read the cache, never the disk. This runs for every visible row
            // on every repaint; a stat here blocks the whole window when a volume is gone.
            let missing = status.isMissing(node.url)
            var marker = ""
            var tip = node.url.path

            // REQ-108 — a glyph as well as colour, never colour alone (REQ-1304).
            switch status.badge(for: node.url) {
            case .unsaved:
                marker = " •"
                tip = "Unsaved changes — \(node.url.path)"
            case .refreshed:
                marker = " ↻"
                tip = "Changed on disk since you last opened it — \(node.url.path)"
            case nil:
                break
            }
            if status.isRemote(node.url) && !missing {
                tip = "On a network drive — \(node.url.path)"
            }

            // REQ-1761 — a leading glyph tells you where the file lives before you
            // click it: ⚠︎ unreachable, ⇅ on a network volume, nothing for local.
            let place = missing ? "⚠︎ " : (status.isRemote(node.url) ? "⇅ " : "")
            name.stringValue = place + node.url.lastPathComponent + marker

            // REQ-1721 — an agent-changed file takes the brand colour, the same indigo
            // the wordmark uses, so a glance down the list finds it. Colour is never the
            // only signal (REQ-1304): the ↻ glyph and the tooltip carry it too.
            switch (missing, status.badge(for: node.url)) {
            case (true, _):          name.textColor = .systemRed
            case (false, .refreshed): name.textColor = MainToolbar.brand
            case (false, .unsaved):   name.textColor = .labelColor
            case (false, nil):        name.textColor = .labelColor
            }
            name.toolTip = tip

            // REQ-1617 — which folder this file is in.
            location.stringValue = store.locationLabel(for: node.url, in: node.containerID)
            location.toolTip = node.url.deletingLastPathComponent().path
        }

        return cell
    }

    /// Single line, never wrapping — the sidebar is narrow and rows are fixed height.
    private func label(size: CGFloat, truncation: NSLineBreakMode) -> NSTextField {
        let field = NSTextField(labelWithString: "")
        field.translatesAutoresizingMaskIntoConstraints = false
        field.font = .systemFont(ofSize: size)
        field.lineBreakMode = truncation
        field.usesSingleLineMode = true
        field.maximumNumberOfLines = 1
        field.cell?.truncatesLastVisibleLine = true
        return field
    }

    /// BUG-2 — clicking a container must expand or collapse it.
    /// Containers are selectable so the click lands; the selection is then converted
    /// into a toggle and cleared, so a container never becomes "the open document".
    public func outlineViewSelectionDidChange(_ notification: Notification) {
        let row = outline.selectedRow
        guard row >= 0 else { return }

        // REQ-1508 — clicking the row opens the picker, then clears the selection.
        if let add = outline.item(atRow: row) as? AddFileNode {
            outline.deselectRow(row)
            let id = add.containerID
            DispatchQueue.main.async { [weak self] in _ = self?.addFiles(to: id) }
            return
        }

        // REQ-116 — create, then prompt for the name.
        if let make = outline.item(atRow: row) as? CreateFileNode {
            outline.deselectRow(row)
            let id = make.containerID
            DispatchQueue.main.async { [weak self] in self?.createFile(in: id) }
            return
        }

        if let node = outline.item(atRow: row) as? ContainerNode {
            if outline.isItemExpanded(node) {
                outline.animator().collapseItem(node)
            } else {
                outline.animator().expandItem(node)
            }
            outline.deselectRow(row)
            return
        }

        guard let node = outline.item(atRow: row) as? FileNode else { return }
        store.lastSelected = node.url
        onSelect?(node.url)
    }

    // MARK: - Context menu (right-click)

    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = outline.clickedRow
        let item = row >= 0 ? outline.item(atRow: row) : nil

        if let node = item as? ContainerNode, let container = container(for: node) {
            add(menu, "Add Files…", #selector(addFilesToClicked))
            add(menu, "New File…", #selector(newFile(_:)))
            add(menu, "New Container…", #selector(newContainer))
            add(menu, "Import Agent Folder…", #selector(importAgentFolder))
            menu.addItem(.separator())
            add(menu, "Expand All", #selector(expandAll))
            add(menu, "Collapse All", #selector(collapseAll))
            menu.addItem(.separator())
            add(menu, "Rename \"\(container.name)\"…", #selector(renameClicked))
            add(menu, "Remove All Files", #selector(removeAllFilesClicked))
            menu.addItem(.separator())
            add(menu, "Delete Container", #selector(deleteClicked))
            add(menu, "Remove All Containers…", #selector(removeAllContainers))
        } else if item is AddFileNode {
            add(menu, "Add Files…", #selector(addFilesToClicked))
        } else if item is FileNode {
            add(menu, "Rename…", #selector(renameClickedFile))
            add(menu, "Remove from Container", #selector(removeClickedFile))
            add(menu, "Reveal in Finder", #selector(revealClickedFile))   // REQ-114
            add(menu, "Copy Path", #selector(copyClickedPath))            // REQ-1617
            menu.addItem(.separator())
            add(menu, "Delete File…", #selector(deleteClickedFileFromDisk))  // REQ-117
        } else {
            add(menu, "New File…", #selector(newFile(_:)))
            add(menu, "New Container", #selector(newContainer))
            add(menu, "Import Agent Folder…", #selector(importAgentFolder))
            if !store.containers.isEmpty {
                menu.addItem(.separator())
                add(menu, "Expand All", #selector(expandAll))
                add(menu, "Collapse All", #selector(collapseAll))
                menu.addItem(.separator())
                add(menu, "Remove All Containers…", #selector(removeAllContainers))
            }
        }
    }

    private func add(_ menu: NSMenu, _ title: String, _ action: Selector) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
    }

    private var clickedContainer: Container? {
        let row = outline.clickedRow
        guard row >= 0 else { return nil }
        if let n = outline.item(atRow: row) as? ContainerNode { return container(for: n) }
        if let n = outline.item(atRow: row) as? FileNode { return store.container(n.containerID) }
        if let a = outline.item(atRow: row) as? AddFileNode { return store.container(a.containerID) }
        if let c = outline.item(atRow: row) as? CreateFileNode { return store.container(c.containerID) }
        return nil
    }

    /// REQ-1722b — tint the whole row when an agent has changed the file.
    ///
    /// The glyph and the brand-coloured name already say so (REQ-1721), but a name is
    /// easy to miss when scanning twenty rows; a band of colour is not. Selection still
    /// wins visually — the wash is faint enough to sit under it rather than fight it.
    public func outlineView(_ v: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        let row = ChangedRowView()
        if let node = item as? FileNode {
            row.isChanged = status.badge(for: node.url) == .refreshed
        }
        return row
    }

    final class ChangedRowView: NSTableRowView {
        var isChanged = false

        override func drawBackground(in dirtyRect: NSRect) {
            super.drawBackground(in: dirtyRect)
            guard isChanged, !isSelected else { return }
            MainToolbar.brandWash.setFill()
            // Inset so the tint reads as a marker on the row, not as a second selection.
            bounds.insetBy(dx: 4, dy: 1).fill()
        }
    }

    public func outlineView(_ v: NSOutlineView, shouldSelectItem item: Any) -> Bool { true }

    // MARK: - REQ-1770 — expand and collapse everything

    @objc public func expandAll() {
        store.containers.forEach { outline.expandItem(node(for: $0)) }
    }

    @objc public func collapseAll() {
        store.containers.forEach { outline.collapseItem(node(for: $0)) }
    }

    /// One control that does whichever is useful: collapse when anything is open,
    /// expand when nothing is. Two buttons for one intention is one too many.
    @objc public func toggleAllContainers() {
        let anyExpanded = store.containers.contains { outline.isItemExpanded(node(for: $0)) }
        anyExpanded ? collapseAll() : expandAll()
    }

    // MARK: - REQ-1771 — remove everything

    /// Removes every container and every file reference. Never touches disk (REQ-106),
    /// which is exactly what the confirmation has to say — otherwise nobody dares press it.
    @objc public func removeAllContainers() {
        let containers = store.containers
        guard !containers.isEmpty else { return }
        let files = containers.reduce(0) { $0 + $1.paths.count }

        guard Confirm.ask(
            title: "Remove all containers?",
            message: """
                \(containers.count) container\(containers.count == 1 ? "" : "s") and \(files) \
                file reference\(files == 1 ? "" : "s") will be removed from MDWatch.

                No files are deleted. Everything stays exactly where it is on disk.
                """,
            confirmTitle: "Remove All") else { return }

        containers.forEach { store.deleteContainer($0.id) }
        reload()
        onLibraryChanged?()
        onSelect?(nil)
    }

    // MARK: - REQ-117 — delete from disk

    /// Deletes the file itself, not just the reference.
    ///
    /// Everything else in MDWatch removes a path from a list and leaves the file alone
    /// (REQ-106). This is the one action that destroys data, so the confirmation must
    /// say WHICH of two very different things is about to happen. Measured on the SMB
    /// share: `trashItem` fails there with "the volume doesn't have one", so removal on
    /// a network volume is permanent.
    @objc private func deleteClickedFileFromDisk() {
        let row = outline.clickedRow
        guard row >= 0, let node = outline.item(atRow: row) as? FileNode else { return }
        deleteFromDisk(node.url, in: node.containerID)
    }

    func deleteFromDisk(_ url: URL, in containerID: UUID) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else {
            store.remove(url, from: containerID)
            status.forget(url)
            reload()
            onLibraryChanged?()
            onSelect?(nil)
            return
        }

        let trash = try? fm.url(for: .trashDirectory, in: .allDomainsMask,
                                appropriateFor: url, create: false)
        let recoverable = trash != nil
        let name = url.lastPathComponent
        let message = recoverable
            ? "\(url.path)\n\nIt goes to the Trash, so you can put it back."
            : """
              \(url.path)

              This volume has no Trash, so the file is deleted PERMANENTLY. \
              It cannot be recovered from this Mac.
              """
        guard Confirm.ask(title: recoverable ? "Move \u{201C}\(name)\u{201D} to the Trash?"
                                             : "Permanently delete \u{201C}\(name)\u{201D}?",
                          message: message,
                          confirmTitle: recoverable ? "Move to Trash" : "Delete Permanently")
        else { return }

        do {
            if recoverable {
                var moved: NSURL?
                try fm.trashItem(at: url, resultingItemURL: &moved)
            } else {
                try fm.removeItem(at: url)
            }
        } catch {
            dialogs.presentError("Could not delete:\n\(url.path)\n\n\(error.localizedDescription)")
            return
        }

        store.remove(url, from: containerID)
        status.forget(url)
        reload()
        onLibraryChanged?()
        onSelect?(nil)
    }

    // MARK: - REQ-116 — rename
    //
    // A modal prompt, not inline editing. Inline was tried three times and broke the
    // sidebar every time: while a field editor is open AppKit consumes the next click
    // to end the edit, so it never becomes a selection and no document opens. The
    // failure is invisible to unit tests and needs a real mouse to reproduce, which is
    // exactly the combination that should not be shipped on a guess. The container
    // rename has used this prompt since the start and has never misbehaved.

    @objc private func renameClickedFile() {
        let row = outline.clickedRow
        guard row >= 0, let node = outline.item(atRow: row) as? FileNode else { return }
        beginRenaming(node.url, in: node.containerID)
    }

    @objc private func rowDoubleClicked() {
        let row = outline.clickedRow
        guard row >= 0, let node = outline.item(atRow: row) as? FileNode else { return }
        beginRenaming(node.url, in: node.containerID)
    }

    func beginRenaming(_ url: URL, in containerID: UUID) {
        guard let typed = TextPrompt.ask(title: "Rename file",
                                         message: url.path,
                                         initial: RenameFile.editableTitle(for: url))
        else { return }

        let fm = FileManager.default
        switch RenameFile.destination(for: url, newName: typed,
                                      exists: { fm.fileExists(atPath: $0.path) }) {
        case .failure(.unchanged), .failure(.emptyName):
            return                                   // nothing changed; leave everything alone
        case .failure(.alreadyExists(let taken)):
            dialogs.presentError("There is already a file called \(taken.lastPathComponent) there.")
        case .success(let destination):
            do {
                // Move first, then update the store. The other order leaves a container
                // pointing at a path that does not exist.
                try fm.moveItem(at: url, to: destination)
            } catch {
                dialogs.presentError("Could not rename:\n\(error.localizedDescription)")
                return
            }
            status.forget(url)
            store.replacePath(url, with: destination, in: containerID)
            reload()
            onLibraryChanged?()
            select(destination)
            onSelect?(destination)
        }
    }

    /// REQ-112 — make a new note and track it, in one step.
    ///
    /// The file is written to disk first: a container is a list of paths, so tracking
    /// something that does not exist would show a row that cannot be opened.
    /// Menu entry: works out which container to use, then defers to `createFile`.
    @objc public func newFile(_ sender: Any?) {
        let targetID: UUID
        if let clicked = clickedContainer { targetID = clicked.id }
        else if let first = store.containers.first?.id { targetID = first }
        else { targetID = store.createContainer(named: "Notes").id }
        createFile(in: targetID)
    }

    /// REQ-116 — name it first, then create it. One prompt, and the file only ever
    /// exists once it has the name the user asked for — no `Untitled` left behind if
    /// they change their mind, which is what the inline version could not promise.
    func createFile(in targetID: UUID) {
        guard let title = TextPrompt.ask(title: "New Markdown file",
                                         message: "It will be created in \(settings.notesFolder.path)",
                                         initial: "Untitled") else { return }

        let folder = settings.notesFolder
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            dialogs.presentError("Could not create the notes folder:\n\(folder.path)\n\n\(error.localizedDescription)")
            return
        }

        let fm = FileManager.default
        switch NewFile.destination(title: title, in: folder, exists: { fm.fileExists(atPath: $0.path) }) {
        case .failure(let why):
            dialogs.presentError(message(for: why))
        case .success(let url):
            do {
                try NewFile.body(for: url.lastPathComponent).write(to: url, atomically: true, encoding: .utf8)
            } catch {
                dialogs.presentError("Could not create the file:\n\(url.path)\n\n\(error.localizedDescription)")
                return
            }
            _ = store.add([url], to: targetID)
            reload()
            onLibraryChanged?()
            select(url)
            onSelect?(url)
        }
    }

    private func message(for failure: NewFile.Failure) -> String {
        switch failure {
        case .emptyName:            return "That name has nothing usable in it."
        case .unsafeName:           return "A file name cannot contain a path."
        case .alreadyExists(let u): return "That file already exists:\n\(u.path)"
        case .couldNotCreate(let m): return m
        }
    }

    /// REQ-1750 — one container per agent folder.
    @objc public func importAgentFolder() {
        guard let root = dialogs.pickFolder(
            prompt: "Choose a folder of agents — each subfolder becomes a container.")
        else { return }

        let agents = FolderImport.scan(root, using: fileSystem)
        guard !agents.isEmpty else {
            dialogs.presentError("""
                No Markdown found in:
                \(root.path)

                Point at a folder whose subfolders hold .md files — an agents directory — \
                or at a single agent's own folder.
                """)
            return
        }
        let result = store.importAgents(agents)
        reload()
        onLibraryChanged?()
        if result.files == 0 && result.containers == 0 {
            dialogs.presentError("Everything in that folder is already tracked.")
        }
    }

    @objc public func newContainer() {
        guard let name = TextPrompt.ask(title: "New Container",
                                        message: "Name this container.",
                                        initial: "Notes") else { return }
        store.createContainer(named: name)
        reload()
        onLibraryChanged?()      // keeps the host and the home screen in step
    }

    @objc private func addFilesToClicked() {
        guard let container = clickedContainer else { return }
        addFiles(to: container.id)
    }

    /// Also used by the File menu — targets the first container when none is clicked.
    @discardableResult
    public func addFiles(to id: UUID? = nil) -> Bool {
        guard let target = id ?? store.containers.first?.id else {
            newContainer()
            return false
        }
        let picked = dialogs.pickFiles(allowedExtensions: FileTypes.markdown)
        guard !picked.isEmpty, store.add(picked, to: target) > 0 else { return false }
        reload()
        return true
    }

    @objc private func renameClicked() {
        guard let container = clickedContainer,
              let name = TextPrompt.ask(title: "Rename Container",
                                        message: "New name.",
                                        initial: container.name) else { return }
        store.rename(container.id, to: name)
        reload()
    }

    @objc private func deleteClicked() {
        guard let container = clickedContainer else { return }
        let count = container.paths.count
        // Deleting drops every file from the container — say so, and say what it does NOT do.
        let detail = count == 0
            ? "The container is empty."
            : "\(count) file\(count == 1 ? "" : "s") will be removed from it. "
              + "The files themselves are not deleted from disk."
        guard Confirm.ask(title: "Delete \u{201C}\(container.name)\u{201D}?",
                          message: detail,
                          confirmTitle: "Delete Container") else { return }
        store.deleteContainer(container.id)
        reload()
        onSelect?(nil)
    }

    @objc private func removeAllFilesClicked() {
        guard let container = clickedContainer, !container.paths.isEmpty else { return }
        guard Confirm.ask(title: "Remove all files from \u{201C}\(container.name)\u{201D}?",
                          message: "The container is kept. The files are not deleted from disk.",
                          confirmTitle: "Remove All") else { return }
        container.urls.forEach { store.remove($0, from: container.id) }
        reload()
        onSelect?(nil)
    }

    @objc private func removeClickedFile() {
        guard let node = outline.item(atRow: outline.clickedRow) as? FileNode else { return }
        store.remove(node.url, from: node.containerID)
        reload()
        onSelect?(nil)
    }

    @objc private func copyClickedPath() {
        guard let node = outline.item(atRow: outline.clickedRow) as? FileNode else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(node.url.path, forType: .string)
    }

    @objc private func revealClickedFile() {
        guard let node = outline.item(atRow: outline.clickedRow) as? FileNode else { return }
        NSWorkspace.shared.activateFileViewerSelecting([node.url])
    }

    // MARK: - Drag and drop onto a container (REQ-902)

    public func outlineView(_ v: NSOutlineView, validateDrop info: NSDraggingInfo,
                            proposedItem item: Any?,
                            proposedChildIndex index: Int) -> NSDragOperation {
        // REQ-1751 — retarget the drop onto the CONTAINER, so the highlight shows which
        // one will receive the files. Without this the row under the cursor lights up
        // and the files land somewhere else, which reads as a bug.
        if let node = item as? ContainerNode {
            v.setDropItem(node, dropChildIndex: NSOutlineViewDropOnItemIndex)
            return .copy
        }
        if let file = item as? FileNode, let owner = containerNode(file.containerID) {
            v.setDropItem(owner, dropChildIndex: NSOutlineViewDropOnItemIndex)
            return .copy
        }
        if let add = item as? AddFileNode, let owner = containerNode(add.containerID) {
            v.setDropItem(owner, dropChildIndex: NSOutlineViewDropOnItemIndex)
            return .copy
        }
        // Empty space: allowed, and it creates a container named after what was dropped.
        return .copy
    }

    private func containerNode(_ id: UUID) -> ContainerNode? {
        store.container(id).map { node(for: $0) }
    }

    public func outlineView(_ v: NSOutlineView, acceptDrop info: NSDraggingInfo,
                            item: Any?, childIndex index: Int) -> Bool {
        guard let dropped = info.draggingPasteboard
                .readObjects(forClasses: [NSURL.self], options: nil) as? [URL],
              !dropped.isEmpty else { return false }

        // REQ-1751 — a dropped FOLDER used to vanish: add() filters by extension, so a
        // directory matched nothing and the drop silently did nothing. Expand it to the
        // Markdown inside, one level, into the container that was dropped on.
        let urls = FolderImport.flatten(dropped, using: fileSystem)
        guard !urls.isEmpty else {
            dialogs.presentError("Nothing to add — that had no Markdown files in it.")
            return false
        }

        let targetID: UUID
        if let node = item as? ContainerNode        { targetID = node.id }
        else if let node = item as? FileNode        { targetID = node.containerID }
        else if let node = item as? AddFileNode     { targetID = node.containerID }
        else if let first = store.containers.first  { targetID = first.id }
        else {
            // Nothing exists yet: name the container after what was dropped.
            let name = dropped.count == 1 ? dropped[0].deletingPathExtension().lastPathComponent
                                          : "Files"
            targetID = store.createContainer(named: name).id
        }

        let added = store.add(urls, to: targetID)
        reload()
        // Without this the new files are never watched, so "an agent changed this"
        // stays silent for everything dropped until the next unrelated reload.
        onLibraryChanged?()

        if added == 0 {
            dialogs.presentError("Already tracked — nothing new was added.")
            return false
        }
        return true
    }

}

/// Small modal text prompt — AppKit has none built in.
enum TextPrompt {
    static func ask(title: String, message: String, initial: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = initial
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let value = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

/// Destructive-action confirmation. Cancel is the default button.
enum Confirm {
    static func ask(title: String, message: String, confirmTitle: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: confirmTitle)
        return alert.runModal() == .alertSecondButtonReturn
    }
}
