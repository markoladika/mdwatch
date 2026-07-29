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
    private let status: FileStatus
    private var outline: NSOutlineView!

    public var onSelect: ((URL?) -> Void)?
    /// Containers or their contents changed — the host may need to react.
    public var onLibraryChanged: (() -> Void)?

    public init(store: ContainerStore, dialogs: DialogPort, status: FileStatus) {
        self.store = store
        self.dialogs = dialogs
        self.status = status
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

    public func refreshExistence() {
        guard !sweeping else { return }
        sweeping = true
        let paths = store.containers.flatMap(\.paths)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let fm = FileManager.default
            let gone = Set(paths.filter { !fm.fileExists(atPath: $0) })
            DispatchQueue.main.async {
                self?.sweeping = false
                self?.status.setMissing(gone)   // no-ops when unchanged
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

    // MARK: - Outline data

    public func outlineView(_ v: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? ContainerNode else { return store.containers.count }
        guard let container = container(for: node) else { return 0 }
        return container.paths.count + 1        // + the "Add File" row (REQ-1508)
    }

    public func outlineView(_ v: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let parent = item as? ContainerNode else { return node(for: store.containers[index]) }
        guard let container = container(for: parent) else { return AddFileNode(containerID: parent.id) }
        let files = nodes(for: container)
        return index < files.count ? files[index] : addNode(for: container)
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

            name.stringValue = (missing ? "⚠︎ " : "") + node.url.lastPathComponent + marker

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
    public func outlineView(_ v: NSOutlineView, shouldSelectItem item: Any) -> Bool { true }

    public func outlineViewSelectionDidChange(_ notification: Notification) {
        let row = outline.selectedRow
        guard row >= 0 else { return }

        // REQ-1508 — clicking the row opens the picker, then clears the selection.
        if let add = outline.item(atRow: row) as? AddFileNode {
            outline.deselectRow(row)
            addFiles(to: add.containerID)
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
            add(menu, "New Container…", #selector(newContainer))
            menu.addItem(.separator())
            add(menu, "Rename \"\(container.name)\"…", #selector(renameClicked))
            add(menu, "Remove All Files", #selector(removeAllFilesClicked))
            menu.addItem(.separator())
            add(menu, "Delete Container", #selector(deleteClicked))
        } else if item is AddFileNode {
            add(menu, "Add Files…", #selector(addFilesToClicked))
        } else if item is FileNode {
            add(menu, "Remove from Container", #selector(removeClickedFile))
            add(menu, "Reveal in Finder", #selector(revealClickedFile))   // REQ-114
            add(menu, "Copy Path", #selector(copyClickedPath))            // REQ-1617
        } else {
            add(menu, "New Container", #selector(newContainer))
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
        return nil
    }

    // MARK: - Actions

    @objc public func newContainer() {
        guard let name = TextPrompt.ask(title: "New Container",
                                        message: "Name this container.",
                                        initial: "Notes") else { return }
        store.createContainer(named: name)
        reload()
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
        // Only a container accepts a drop; a file row redirects to its container.
        if item is ContainerNode || item is FileNode || item is AddFileNode { return .copy }
        return store.containers.isEmpty ? [] : .copy
    }

    public func outlineView(_ v: NSOutlineView, acceptDrop info: NSDraggingInfo,
                            item: Any?, childIndex index: Int) -> Bool {
        guard let urls = info.draggingPasteboard
                .readObjects(forClasses: [NSURL.self], options: nil) as? [URL] else { return false }

        let targetID: UUID?
        if let node = item as? ContainerNode              { targetID = node.id }
        else if let node = item as? FileNode              { targetID = node.containerID }
        else if let node = item as? AddFileNode           { targetID = node.containerID }
        else                                              { targetID = store.containers.first?.id }

        guard let id = targetID, store.add(urls, to: id) > 0 else { return false }
        reload()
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
