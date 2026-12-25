import AppKit
import MDCore

// REQ-901/902/1105 — containers in the sidebar, as an outline.
//
// This file is the view: what the outline shows and what a click selects. What the rows
// are lives in SidebarNodes, how a row is drawn in SidebarRows, the right-click menu in
// SidebarMenu, what the actions do in SidebarActions, drag and drop in SidebarDrop.

public final class SidebarViewController: NSViewController,
                                          NSOutlineViewDataSource, NSOutlineViewDelegate,
                                          NSMenuDelegate {

    let store: ContainerStore
    let dialogs: DialogPort
    let fileSystem: FileSystemPort
    let settings: Settings
    let status: FileStatus
    let tree = SidebarTree()
    var outline: NSOutlineView!

    public var onSelect: ((URL?) -> Void)?
    /// The user's home folder, for telling which folders macOS guards. Set by the host.
    public var gatedHome: URL?
    /// A greyed or preview row was clicked: open a file that is not tracked.
    public var onOpenUntracked: ((URL) -> Void)?
    /// The file being previewed, shown as its own row when no container lists it.
    var previewURL: URL?
    /// True while the selection is being put back by code, so it is not taken for a click.
    var isRestoringSelection = false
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
        // The one column is as wide as the sidebar, whatever the sidebar's width: a fixed
        // width put the buttons at a row's trailing edge half outside the visible part.
        column.resizingMask = .autoresizingMask
        outline.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.rowSizeStyle = .small
        outline.indentationPerLevel = 14
        outline.floatsGroupRows = false
        outline.backgroundColor = .clear
        outline.dataSource = self
        outline.delegate = self
        outline.allowsMultipleSelection = true       // several greyed rows, added in one go
        outline.registerForDraggedTypes([.fileURL])
        // REQ-116 — double-click a file name to rename it. Single click still opens.
        outline.target = self
        outline.doubleAction = #selector(rowDoubleClicked)
        outline.menu = { let m = NSMenu(); m.delegate = self; return m }()
        scroll.documentView = outline

        // REQ-1405 — compact chrome, not a toolbar strip.
        let addContainer = NSButton(title: "+ Container", target: self, action: #selector(newContainer))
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

    public override func viewDidLayout() {
        super.viewDidLayout()
        outline.sizeLastColumnToFit()
    }

    public override func viewDidAppear() {
        super.viewDidAppear()
        store.containers.forEach { outline.expandItem(tree.node(for: $0)) }
    }

    // MARK: - Reloading and selecting

    /// REQ-1512/1513 — repaint rows without disturbing selection or expansion.
    public func refreshBadges() {
        guard let outline else { return }
        outline.reloadData(forRowIndexes: IndexSet(integersIn: 0..<outline.numberOfRows),
                           columnIndexes: IndexSet(integer: 0))
    }

    public func reload() {
        // The view may not exist yet: a file can be handed over before launch finishes.
        guard outline != nil else { return }
        let expanded = Set(store.containers.map { tree.node(for: $0) }
                            .filter { outline.isItemExpanded($0) }
                            .map(\.id))
        tree.prune(keeping: Set(store.containers.map(\.id)))
        tree.libraryChanged()

        redraw(expanding: expanded)
        refreshNeighbours()
        onLibraryChanged?()
    }

    /// Rebuilds the rows, keeping what was expanded and what was selected.
    private func redraw(expanding expanded: Set<UUID>? = nil) {
        let open = expanded ?? Set(store.containers.map { tree.node(for: $0) }
                                    .filter { outline.isItemExpanded($0) }.map(\.id))
        let selected = selectedURL
        outline.reloadData()
        for c in store.containers where open.contains(c.id) || open.isEmpty {
            outline.expandItem(tree.node(for: c))
        }
        if let selected { mark(selected) }
    }

    /// REQ — the greyed rows. Lists each container's folders off the main thread and
    /// redraws when what they hold has changed.
    public func refreshNeighbours() {
        guard outline != nil else { return }
        // REQ-1780 — never list a TCC-gated folder in the background: Documents, Downloads
        // and Desktop raise a permission prompt when read without the user asking.
        let home = settings.notesFolder.deletingLastPathComponent().deletingLastPathComponent()
        let folders = Array(Set(store.containers.flatMap(Neighbours.folders(of:))))
            .filter { !ProtectedFolders.isGated(URL.file($0 + "/x"), home: gatedHome ?? home) }
        fileSystem.run({ [fileSystem] () -> [String: [URL]] in
            var listing: [String: [URL]] = [:]
            for folder in folders {
                listing[folder] = FileTypes.filter(fileSystem.contents(of: URL(fileURLWithPath: folder, isDirectory: true)))
            }
            return listing
        }) { [weak self] result in
            guard let self, case .success(let listing) = result, listing != self.tree.listing else { return }
            self.tree.listing = listing
            self.redraw()
        }
    }

    /// The greyed rows currently shown under a container.
    public func neighbours(of containerID: UUID) -> [URL] {
        store.container(containerID).map { tree.neighbourNodes(for: $0).map(\.url) } ?? []
    }

    /// Shows `url` as the file being previewed (nil: nothing is).
    public func showPreview(_ url: URL?) {
        guard outline != nil, previewURL != url else { return }
        previewURL = url
        redraw()
    }

    /// The row for `url`: its tracked row, else its greyed row, else the preview row.
    func row(for url: URL) -> Int {
        for container in store.containers {
            let node: NSObject? = container.paths.contains(url.path) ? tree.file(url, in: container.id)
                : (tree.neighbourNodes(for: container).first { $0.url == url })
            guard let node else { continue }
            outline.expandItem(tree.node(for: container))
            let row = outline.row(forItem: node)
            if row >= 0 { return row }
        }
        return previewURL == url ? outline.row(forItem: tree.preview(url)) : -1
    }

    /// Selects the row for `url`, which tells the host through `onSelect`.
    public func select(_ url: URL) {
        guard outline != nil else { return }
        let row = row(for: url)
        if row >= 0 { outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
    }

    /// Highlights the row for `url` WITHOUT telling the host — it already has it open.
    public func mark(_ url: URL) {
        guard outline != nil else { return }
        let row = row(for: url)
        guard row >= 0, outline.selectedRow != row else { return }
        isRestoringSelection = true
        outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        isRestoringSelection = false
    }

    private var selectedURL: URL? {
        guard outline.selectedRowIndexes.count == 1 else { return nil }
        switch outline.item(atRow: outline.selectedRow) {
        case let n as FileNode:      return n.url
        case let n as NeighbourNode: return n.url
        case let n as PreviewNode:   return n.url
        default:                     return nil
        }
    }

    /// Puts the selection back after the user cancelled leaving a document (REQ-110).
    public func reselect(_ url: URL?) {
        if let url { mark(url) } else { clearSelection() }
    }

    /// REQ-128 — clear the selection without telling the host; it already knows.
    public func clearSelection() {
        outline?.deselectAll(nil)
    }

    func container(for node: ContainerNode) -> Container? { store.container(node.id) }

    // MARK: - Outline data

    /// The preview row sits above the containers, and only when no container shows the
    /// file as one of its own or as a neighbour.
    private var loosePreview: PreviewNode? {
        guard let url = previewURL else { return nil }
        let shown = store.containers.contains { c in
            c.paths.contains(url.path) || tree.neighbourNodes(for: c).contains { $0.url == url }
        }
        return shown ? nil : tree.preview(url)
    }

    public func outlineView(_ v: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? ContainerNode else {
            return store.containers.count + (loosePreview == nil ? 0 : 1)
        }
        return container(for: node).map { tree.children(of: $0).count } ?? 0
    }

    public func outlineView(_ v: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let parent = item as? ContainerNode else {
            if let preview = loosePreview {
                return index == 0 ? preview : tree.node(for: store.containers[index - 1])
            }
            return tree.node(for: store.containers[index])
        }
        guard let container = container(for: parent) else { return tree.action(.addFile, in: parent.id) }
        return tree.children(of: container)[index]
    }

    public func outlineView(_ v: NSOutlineView, isItemExpandable item: Any) -> Bool {
        item is ContainerNode
    }

    public func outlineView(_ v: NSOutlineView, shouldSelectItem item: Any) -> Bool { true }

    public func outlineView(_ v: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
        SidebarRows.cell(for: item, store: store, status: status, settings: settings, target: self)
    }

    public func outlineView(_ v: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        let row = ChangedRowView()
        if let node = item as? FileNode {
            row.isChanged = status.badge(for: node.url) == .refreshed
        }
        return row
    }

    // MARK: - Clicks

    /// A click selects; the selection is turned into what the row means, and for
    /// everything except a file it is cleared again — a container or an action row is
    /// never "the open document" (BUG-2).
    public func outlineViewSelectionDidChange(_ notification: Notification) {
        // Several rows selected is a selection to act on, not a file to open.
        guard !isRestoringSelection, outline.selectedRowIndexes.count == 1 else { return }
        let row = outline.selectedRow

        switch outline.item(atRow: row) {
        case let action as ActionNode:
            outline.deselectRow(row)
            // One turn later: the handlers open panels, which must not start inside a
            // selection callback.
            DispatchQueue.main.async { [weak self] in
                switch action.kind {
                case .addFile:    _ = self?.addFiles(to: action.containerID)
                case .createFile: self?.createFile(in: action.containerID)
                }
            }
        case let node as ContainerNode:
            if outline.isItemExpanded(node) { outline.animator().collapseItem(node) }
            else { outline.animator().expandItem(node) }
            outline.deselectRow(row)
        case let node as FileNode:
            store.lastSelected = node.url
            onSelect?(node.url)
        case let node as NeighbourNode:
            onOpenUntracked?(node.url)
        case let node as PreviewNode:
            onOpenUntracked?(node.url)
        default:
            break
        }
    }

    @objc func rowDoubleClicked() {
        guard let node = clickedFile else { return }
        beginRenaming(node.url, in: node.containerID)
    }

    // MARK: - What was clicked

    var clickedItem: Any? {
        let row = outline.clickedRow
        return row >= 0 ? outline.item(atRow: row) : nil
    }

    var clickedFile: FileNode? { clickedItem as? FileNode }

    var clickedContainer: Container? {
        switch clickedItem {
        case let n as ContainerNode: return container(for: n)
        case let n as FileNode:      return store.container(n.containerID)
        case let n as ActionNode:    return store.container(n.containerID)
        case let n as NeighbourNode: return store.container(n.containerID)
        default:                     return nil
        }
    }

    /// The greyed rows a command applies to: every selected one when the click was on
    /// the selection, else just the one clicked.
    var clickedNeighbours: [NeighbourNode] {
        let selected = outline.selectedRowIndexes.compactMap { outline.item(atRow: $0) as? NeighbourNode }
        guard let clicked = clickedItem as? NeighbourNode else { return selected }
        return selected.contains(clicked) ? selected : [clicked]
    }

    // MARK: - REQ-1770 — expand and collapse everything

    @objc public func expandAll() {
        store.containers.forEach { outline.expandItem(tree.node(for: $0)) }
    }

    @objc public func collapseAll() {
        store.containers.forEach { outline.collapseItem(tree.node(for: $0)) }
    }

    /// One control that does whichever is useful: collapse when anything is open,
    /// expand when nothing is.
    @objc public func toggleAllContainers() {
        let anyExpanded = store.containers.contains { outline.isItemExpanded(tree.node(for: $0)) }
        anyExpanded ? collapseAll() : expandAll()
    }
}
