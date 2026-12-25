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

        outline.reloadData()
        for c in store.containers where expanded.contains(c.id) || expanded.isEmpty {
            outline.expandItem(tree.node(for: c))
        }
        onLibraryChanged?()
    }

    /// Selects the row for `url`, which tells the host through `onSelect`.
    public func select(_ url: URL) {
        guard outline != nil else { return }
        guard let container = store.containers.first(where: { $0.paths.contains(url.path) }) else { return }
        outline.expandItem(tree.node(for: container))
        let row = outline.row(forItem: tree.file(url, in: container.id))
        if row >= 0 { outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
    }

    /// Puts the selection back after the user cancelled leaving a document (REQ-110).
    public func reselect(_ url: URL?) {
        if let url { select(url) } else { clearSelection() }
    }

    /// REQ-128 — clear the selection without telling the host; it already knows.
    public func clearSelection() {
        outline?.deselectAll(nil)
    }

    func container(for node: ContainerNode) -> Container? { store.container(node.id) }

    // MARK: - Outline data

    public func outlineView(_ v: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? ContainerNode else { return store.containers.count }
        return container(for: node).map { tree.children(of: $0).count } ?? 0
    }

    public func outlineView(_ v: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let parent = item as? ContainerNode else { return tree.node(for: store.containers[index]) }
        guard let container = container(for: parent) else { return tree.action(.addFile, in: parent.id) }
        return tree.children(of: container)[index]
    }

    public func outlineView(_ v: NSOutlineView, isItemExpandable item: Any) -> Bool {
        item is ContainerNode
    }

    public func outlineView(_ v: NSOutlineView, shouldSelectItem item: Any) -> Bool { true }

    public func outlineView(_ v: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
        SidebarRows.cell(for: item, store: store, status: status, settings: settings)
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
        let row = outline.selectedRow
        guard row >= 0 else { return }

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
        default:                     return nil
        }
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
