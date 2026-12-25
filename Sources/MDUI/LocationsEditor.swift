import AppKit
import MDCore

// The other machines, as a table the user can read and fix: what the folder is called
// there, where it appears here, how to mount it, how to reach it over ssh.

final class LocationsEditor: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {

    private struct Column {
        let id: String, title: String, width: CGFloat, placeholder: String
        let get: (Location) -> String
        let set: (inout Location, String) -> Void
    }

    private static func optional(_ text: String) -> String? { text.isEmpty ? nil : text }

    private let columns: [Column] = [
        Column(id: "name", title: "Name", width: 80, placeholder: "s20",
               get: { $0.name }, set: { $0.name = $1 }),
        Column(id: "local", title: "Folder on this Mac", width: 150, placeholder: "/Volumes/dev",
               get: { $0.localRoot }, set: { $0.localRoot = $1 }),
        Column(id: "remote", title: "Same folder on that machine", width: 170, placeholder: "/home/you/dev",
               get: { $0.remoteRoot ?? "" }, set: { $0.remoteRoot = LocationsEditor.optional($1) }),
        Column(id: "ssh", title: "ssh host", width: 90, placeholder: "none",
               get: { $0.sshHost ?? "" }, set: { $0.sshHost = LocationsEditor.optional($1) }),
        Column(id: "mount", title: "Mount address", width: 190, placeholder: "smb://you@host/share",
               get: { $0.mountURL ?? "" }, set: { $0.mountURL = LocationsEditor.optional($1) }),
    ]

    private let store: LocationStore
    private let test: (Location, @escaping (String) -> Void) -> Void
    private var rows: [Location] = []
    private var sheet: NSWindow?
    private var table: NSTableView!
    private var status: NSTextField!

    init(store: LocationStore, test: @escaping (Location, @escaping (String) -> Void) -> Void) {
        self.store = store
        self.test = test
    }

    func present(over parent: NSWindow) {
        rows = store.all
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 280),
                              styleMask: [.titled], backing: .buffered, defer: false)

        table = NSTableView()
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 22
        for column in columns {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.id))
            c.title = column.title
            c.width = column.width
            table.addTableColumn(c)
        }
        table.dataSource = self
        table.delegate = self

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        status = NSTextField(wrappingLabelWithString:
            "A path under “same folder on that machine” opens the file under “folder on this Mac”. With an ssh host, files are read and written over ssh.")
        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor

        let buttons = NSStackView(views: [
            NSButton(title: "+", target: self, action: #selector(add)),
            NSButton(title: "−", target: self, action: #selector(remove)),
            NSButton(title: "Test", target: self, action: #selector(testSelected)),
            NSView(),
            NSButton(title: "Done", target: self, action: #selector(done)),
        ])
        (buttons.views.last as? NSButton)?.keyEquivalent = "\r"

        let stack = NSStackView(views: [scroll, status, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        [scroll, status, buttons].forEach { $0.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true }
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 130).isActive = true

        window.contentView = stack
        sheet = window
        parent.beginSheet(window)
    }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ t: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier.rawValue, let column = columns.first(where: { $0.id == id }) else { return nil }
        let field = NSTextField(string: column.get(rows[row]))
        field.placeholderString = column.placeholder
        field.isBordered = false
        field.drawsBackground = false
        field.font = .systemFont(ofSize: 12)
        field.lineBreakMode = .byTruncatingMiddle
        field.delegate = self
        field.identifier = NSUserInterfaceItemIdentifier(id)
        field.tag = row
        return field
    }

    func controlTextDidEndEditing(_ note: Notification) {
        guard let field = note.object as? NSTextField, field.tag < rows.count,
              let column = columns.first(where: { $0.id == field.identifier?.rawValue }) else { return }
        column.set(&rows[field.tag], field.stringValue.trimmingCharacters(in: .whitespaces))
        commit()
    }

    /// Rows without the two things a location needs are kept on screen but not saved.
    private func commit() {
        store.replaceAll(rows.filter { !$0.name.isEmpty && $0.localRoot.hasPrefix("/") })
    }

    // MARK: - Buttons

    @objc private func add() {
        rows.append(Location(name: "", localRoot: ""))
        table.reloadData()
        table.editColumn(0, row: rows.count - 1, with: nil, select: true)
    }

    @objc private func remove() {
        guard table.selectedRow >= 0 else { return }
        rows.remove(at: table.selectedRow)
        table.reloadData()
        commit()
    }

    @objc private func testSelected() {
        sheet?.makeFirstResponder(nil)                       // commit the field being edited
        guard table.selectedRow >= 0, table.selectedRow < rows.count else {
            status.stringValue = "Select a row to test."
            return
        }
        let location = rows[table.selectedRow]
        status.stringValue = "Testing \(location.name)…"
        test(location) { [weak self] result in self?.status.stringValue = result }
    }

    @objc private func done() {
        sheet?.makeFirstResponder(nil)
        guard let sheet, let parent = sheet.sheetParent else { return }
        parent.endSheet(sheet)
        self.sheet = nil
    }
}
