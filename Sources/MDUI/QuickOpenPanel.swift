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

    /// One line in the list: a file, where it was found, and the line to show.
    public struct Row: Equatable {
        public let url: URL
        public let detail: String
        public let line: Int?
        public init(url: URL, detail: String, line: Int? = nil) {
            self.url = url; self.detail = detail; self.line = line
        }
    }

    private let store: ContainerStore
    /// Finds what the text could mean (PathResolver, through the app's one open route).
    /// Asks disks and machines, so it answers later.
    private let resolve: (String, @escaping (ResolveOutcome?) -> Void) -> Void

    private var panel: NSPanel?
    /// The window to hand focus back to. Closing a panel without restoring it leaves the
    /// app with NO key window, and every later click goes to making a window key.
    private weak var parentWindow: NSWindow?
    private var field: NSTextField!
    private var table: NSTableView!
    private var hint: NSTextField!
    private var resignObserver: NSObjectProtocol?

    private var rows: [Row] = []
    /// The three sources of rows: tracked files by name, what the resolver found, and
    /// lines inside files. Each answers in its own time.
    private var tracked: [Row] = []
    private var found: [Row] = []
    private var inFiles: [Row] = []
    private var outcome: ResolveOutcome?

    /// Finds the words in the library's files. Reads files, so it answers later.
    public var searchContents: ((String, @escaping ([SearchHit]) -> Void) -> Void)?
    /// Bumped on every keystroke; an answer for an older query is dropped.
    private var generation = 0
    private var isLooking = false
    private var openWhenFound = false
    private var debounce: DispatchWorkItem?

    /// Called with the chosen file. The host decides how to place and open it.
    public var onOpen: ((URL, Int?) -> Void)?

    public init(store: ContainerStore,
                resolve: @escaping (String, @escaping (ResolveOutcome?) -> Void) -> Void) {
        self.store = store
        self.resolve = resolve
    }

    // MARK: - Presenting

    /// `prefill` puts text in the field and searches for it at once — used when several
    /// files fit something pasted elsewhere.
    public func present(over parent: NSWindow?, prefill: String = "") {
        if panel != nil {
            if prefill.isEmpty { close(); return }   // ⌘K again closes it
            field.stringValue = prefill
            update(prefill)
            return
        }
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
        field.placeholderString = "Paste a path or link, type part of a name, or words to find in your files"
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
        Foreground.show(p)
        p.makeFirstResponder(field)
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: p, queue: .main) { [weak self] _ in
                self?.close()
            }
        field.stringValue = prefill
        update(prefill)
    }

    public func close() {
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
            self.resignObserver = nil
        }
        panel?.orderOut(nil)
        panel = nil
        rows = []
        generation += 1
        debounce?.cancel()
        // Give focus back explicitly. `orderOut` only removes the panel; it does not
        // promote anything in its place, so without this NSApp.keyWindow is nil.
        Foreground.show(parentWindow)
    }

    // MARK: - Query

    public func controlTextDidChange(_ note: Notification) {
        update(field.stringValue)
    }

    private func update(_ query: String) {
        generation += 1
        let asked = generation
        openWhenFound = false
        debounce?.cancel()

        // Tracked files answer at once; they need no disk.
        tracked = QuickOpen.search(query, in: store.containers).map { Row(url: $0.url, detail: $0.container) }
        found = []; inFiles = []; outcome = nil
        rows = tracked
        let empty = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        isLooking = !empty
        render(empty ? "Paste a path or link from this Mac or another machine, or type part of a file name" : "Looking…")
        guard !empty else { return }

        // Everything else is asked a moment after typing stops.
        let work = DispatchWorkItem { [weak self] in
            self?.resolve(query) { [weak self] outcome in
                guard let self, asked == self.generation, self.panel != nil else { return }
                self.isLooking = false
                self.outcome = outcome
                self.found = (outcome?.matches ?? []).map {
                    Row(url: $0.url, detail: $0.via + " — " + $0.url.deletingLastPathComponent().path, line: $0.line)
                }
                self.merge()
                if self.openWhenFound { self.openSelected() }
            }
            // A pasted path is a file to find, not words to look for inside files.
            guard !query.contains("/") else { return }
            self?.searchContents?(query) { [weak self] hits in
                guard let self, asked == self.generation, self.panel != nil else { return }
                self.inFiles = hits.map { Row(url: $0.url, detail: "line \($0.line):  \($0.text)", line: $0.line) }
                if !self.isLooking { self.merge() }
            }
        }
        debounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
    }

    private func merge() {
        // What the resolver found leads; tracked matches it did not mention follow; lines
        // inside files come last.
        let chosen = table.selectedRow >= 0 && table.selectedRow < rows.count ? rows[table.selectedRow] : nil
        rows = found + tracked.filter { row in !found.contains { $0.url == row.url } } + inFiles
        defer { if let chosen, let at = rows.firstIndex(of: chosen), at > 0 { table.selectRowIndexes(IndexSet(integer: at), byExtendingSelection: false) } }
        if rows.isEmpty {
            let tried = (outcome?.tried ?? []).prefix(6).joined(separator: " · ")
            render(tried.isEmpty ? "Nothing found" : "Nothing found. Looked in: " + tried)
        } else if outcome?.certain != nil {
            render("Return opens " + rows[0].url.path)
        } else {
            let lines = inFiles.isEmpty ? "" : " · \(inFiles.count) line\(inFiles.count == 1 ? "" : "s") in files"
            render("\(rows.count - inFiles.count) file\(rows.count - inFiles.count == 1 ? "" : "s")\(lines) — choose one")
        }
    }

    private func render(_ status: String) {
        hint.stringValue = status
        table.reloadData()
        if !rows.isEmpty { table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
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
        guard !rows.isEmpty else { return }
        let next = max(0, min(rows.count - 1, table.selectedRow + delta))
        table.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
        table.scrollRowToVisible(next)
    }

    @objc private func openSelected() {
        // Return pressed while still looking, with nothing to pick yet: open the moment
        // something is found.
        if isLooking && rows.isEmpty { openWhenFound = true; return }
        let index = table.selectedRow
        guard index >= 0, index < rows.count else { return }
        let chosen = rows[index]

        close()
        // One runloop turn later: opening can raise the unsaved-changes prompt, and
        // starting a modal from inside a text field's key handler, while the panel is
        // being torn down, hangs the app.
        DispatchQueue.main.async { [weak self] in
            self?.onOpen?(chosen.url, chosen.line)
        }
    }

    // MARK: - Results

    public func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    public func tableView(_ t: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let m = rows[row]
        let cell = NSTableCellView()

        let name = NSTextField(labelWithString: m.url.lastPathComponent)
        name.font = .systemFont(ofSize: 13)
        name.lineBreakMode = .byTruncatingMiddle
        name.translatesAutoresizingMaskIntoConstraints = false

        let where_ = NSTextField(labelWithString: m.detail)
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
