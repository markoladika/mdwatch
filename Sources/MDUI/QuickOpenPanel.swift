import AppKit
import MDCore

// REQ-119 — ⌘K. One field: paste a path, or type to find a tracked file.
//
// A free-standing panel, deliberately. Editing inside the outline row cost four failed
// attempts (REQ-116): while a field editor lives inside a table, AppKit routes clicks
// and selection through it in ways that are hard to predict and impossible to unit test.
// A panel owns its own field and its own table, and nothing else competes for focus.

public final class QuickOpenPanel: NSObject, NSTextFieldDelegate,
                                   NSTableViewDataSource, NSTableViewDelegate {

    private let store: ContainerStore
    private let home: URL
    /// Finds where a typed path really is (REQ-121). Asks the disk, so it answers later
    /// and never on the caller's turn.
    private let locate: (URL, @escaping (URL?) -> Void) -> Void
    /// Bumped on every keystroke; an answer for an older query is dropped.
    private var generation = 0
    private var isLocating = false
    private var openWhenLocated = false

    private var panel: NSPanel?
    /// The window to hand focus back to. Closing a panel without restoring it leaves the
    /// app with NO key window, and every later click goes to making a window key rather
    /// than to doing what it was aimed at.
    private weak var parentWindow: NSWindow?
    private var field: NSTextField!
    private var table: NSTableView!
    private var hint: NSTextField!

    /// REQ-119b — closes the panel as soon as it stops being the key window, which is
    /// what a click anywhere else amounts to. `hidesOnDeactivate` only covers leaving
    /// the app entirely; clicking the document behind it would otherwise leave the
    /// panel floating with no focus.
    private var resignObserver: NSObjectProtocol?

    private var matches: [QuickOpen.Match] = []
    /// Set when the query names a real file — Return opens it directly.
    private var directPath: URL?

    /// Called with the chosen file. The host decides how to track and open it.
    public var onOpen: ((URL) -> Void)?

    public init(store: ContainerStore, home: URL,
                locate: @escaping (URL, @escaping (URL?) -> Void) -> Void) {
        self.store = store
        self.home = home
        self.locate = locate
    }

    // MARK: - Presenting

    public func present(over parent: NSWindow?) {
        if panel != nil { close(); return }          // ⌘K again closes it
        parentWindow = parent

        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 320),
                        styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.isMovableByWindowBackground = true
        p.level = .floating
        p.hidesOnDeactivate = true

        let root = NSView()

        field = NSTextField()
        field.placeholderString = "Open a path, or type to find a file"
        field.font = .systemFont(ofSize: 15)
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.delegate = self
        field.translatesAutoresizingMaskIntoConstraints = false

        // A pasted path is longer than the panel. Without this the field wraps, grows
        // downward and pushes the results off the bottom — one line that scrolls is what
        // a search box should be.
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingHead   // the END of a path identifies the file
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.maximumNumberOfLines = 1
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        hint = NSTextField(labelWithString: "")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        // The hint carries a full path too, so it gets the same treatment.
        hint.usesSingleLineMode = true
        hint.lineBreakMode = .byTruncatingHead
        hint.cell?.truncatesLastVisibleLine = true
        hint.translatesAutoresizingMaskIntoConstraints = false

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false

        table = NSTableView()
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("m"))
        col.width = 520
        table.addTableColumn(col)
        table.headerView = nil
        table.rowSizeStyle = .medium
        table.backgroundColor = .clear
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(openSelected)
        scroll.documentView = table

        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false

        [field, divider, scroll, hint].forEach(root.addSubview)
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: root.topAnchor, constant: 18),
            field.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            field.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            // Pin the height too: a field that cannot grow cannot push the list away.
            field.heightAnchor.constraint(equalToConstant: 22),

            divider.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 12),
            divider.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: root.trailingAnchor),

            scroll.topAnchor.constraint(equalTo: divider.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: hint.topAnchor, constant: -6),

            hint.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            hint.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            hint.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10),
        ])

        p.contentView = root
        panel = p
        if let parent {
            p.setFrameOrigin(NSPoint(x: parent.frame.midX - 280,
                                     y: parent.frame.maxY - 260))
        } else {
            p.center()
        }
        p.makeKeyAndOrderFront(nil)
        p.makeFirstResponder(field)
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: p, queue: .main) { [weak self] _ in
                self?.close()
            }
        update("")
    }

    public func close() {
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
            self.resignObserver = nil
        }
        panel?.orderOut(nil)
        panel = nil
        matches = []
        directPath = nil
        // Give focus back explicitly. `orderOut` only removes the panel; it does not
        // promote anything in its place, so without this NSApp.keyWindow is nil.
        parentWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: - Query

    public func controlTextDidChange(_ note: Notification) {
        update(field.stringValue)
    }

    private func update(_ query: String) {
        let typed = QuickOpen.path(from: query, home: home)
        matches = QuickOpen.search(query, in: store.containers)
        directPath = nil
        openWhenLocated = false
        generation += 1
        isLocating = typed != nil
        render(query, typed: typed)

        guard let typed else { return }
        let asked = generation
        locate(typed) { [weak self] found in
            guard let self, asked == self.generation, self.panel != nil else { return }
            self.isLocating = false
            self.directPath = found
            self.render(query, typed: typed)
            if self.openWhenLocated { self.openSelected() }
        }
    }

    private func render(_ query: String, typed: URL?) {
        if let directPath {
            hint.stringValue = directPath == typed
                ? "Return opens \(directPath.path)"
                : "Found on a mounted drive — \(directPath.path)"
        } else if isLocating {
            hint.stringValue = "Looking…"
        } else if typed != nil {
            hint.stringValue = "No file at that path, or on any mounted drive"
        } else if query.trimmingCharacters(in: .whitespaces).isEmpty {
            hint.stringValue = "Paste a full path, or type part of a file name"
        } else {
            hint.stringValue = matches.isEmpty ? "No match in your containers"
                                               : "\(matches.count) match\(matches.count == 1 ? "" : "es")"
        }
        table.reloadData()
        if !matches.isEmpty {
            table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
    }

    /// Return opens; Escape closes; the arrows move through results.
    public func control(_ control: NSControl, textView: NSTextView,
                        doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            openSelected()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            close()
            return true
        case #selector(NSResponder.moveDown(_:)):
            move(by: 1); return true
        case #selector(NSResponder.moveUp(_:)):
            move(by: -1); return true
        default:
            return false
        }
    }

    private func move(by delta: Int) {
        guard !matches.isEmpty else { return }
        let next = max(0, min(matches.count - 1, table.selectedRow + delta))
        table.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
        table.scrollRowToVisible(next)
    }

    @objc private func openSelected() {
        // A real path wins: if the user pasted one, that is unambiguously what they meant.
        // Return pressed before the path was found: open it the moment it is.
        if isLocating { openWhenLocated = true; return }
        let chosen: URL?
        if let directPath {
            chosen = directPath
        } else {
            let row = table.selectedRow
            chosen = (row >= 0 && row < matches.count) ? matches[row].url : nil
        }
        guard let url = chosen else { return }

        close()
        // Deferred out of this callback on purpose. Opening a document can raise the
        // unsaved-changes prompt, and `NSAlert.runModal` starts a NESTED run loop.
        // Starting one from inside a text field's key handler, while the panel is being
        // torn down, hangs the app. One runloop turn later, both are settled.
        DispatchQueue.main.async { [weak self] in
            self?.onOpen?(url)
        }
    }

    // MARK: - Results

    public func numberOfRows(in tableView: NSTableView) -> Int { matches.count }

    public func tableView(_ t: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let m = matches[row]
        let cell = NSTableCellView()

        let name = NSTextField(labelWithString: m.url.lastPathComponent)
        name.font = .systemFont(ofSize: 13)
        name.lineBreakMode = .byTruncatingMiddle
        name.translatesAutoresizingMaskIntoConstraints = false

        let where_ = NSTextField(labelWithString: m.container)
        where_.font = .systemFont(ofSize: 11)
        where_.textColor = .secondaryLabelColor
        where_.lineBreakMode = .byTruncatingHead
        where_.translatesAutoresizingMaskIntoConstraints = false

        cell.addSubview(name); cell.addSubview(where_)
        cell.textField = name
        NSLayoutConstraint.activate([
            name.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 20),
            name.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            where_.leadingAnchor.constraint(equalTo: name.trailingAnchor, constant: 10),
            where_.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -20),
            where_.centerYAnchor.constraint(equalTo: name.centerYAnchor),
        ])
        return cell
    }
}
