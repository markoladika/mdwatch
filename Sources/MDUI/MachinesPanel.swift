import AppKit
import MDCore

// Other machines, as simply as it can be said: one field to paste how you connect, and
// the list of machines already saved.
//
// Opened from "No file found" it also carries what was being looked for; connecting to a
// machine, or picking a saved one, then looks for that file there.

public final class MachinesPanel: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {

    /// Tries to reach a machine from pasted text. Answers with the saved machine, or nil
    /// and the reason.
    public var connect: ((SSHTarget, @escaping (Location?, String) -> Void) -> Void)?
    public var machines: (() -> [Location])?
    public var forget: ((Location) -> Void)?
    /// Look for `text` on this machine.
    public var lookFor: ((String, Location) -> Void)?

    private var sheet: NSWindow?
    private var field: NSTextField!
    private var status: NSTextField!
    private var table: NSTableView!
    private var lookButton: NSButton!
    private var rows: [Location] = []
    /// What was being opened when the panel was asked for. Empty when opened from the menu.
    private var wanted = ""

    public override init() {}

    public func present(over parent: NSWindow, lookingFor text: String = "") {
        guard sheet == nil else { return }
        wanted = text
        rows = machines?() ?? []

        let title = NSTextField(labelWithString: wanted.isEmpty ? "Other machines" : "Look on another machine")
        title.font = .systemFont(ofSize: 14, weight: .semibold)

        let what = NSTextField(wrappingLabelWithString: wanted.isEmpty
            ? "Files on a machine you can reach with ssh open here like local ones."
            : "Looking for: \(wanted)")
        what.font = .systemFont(ofSize: 11)
        what.textColor = .secondaryLabelColor
        what.lineBreakMode = .byTruncatingMiddle
        what.maximumNumberOfLines = 2

        field = NSTextField()
        field.placeholderString = "Paste how you connect — for example: ssh you@server"
        field.delegate = self
        let connectButton = NSButton(title: "Connect", target: self, action: #selector(connectPasted))
        connectButton.keyEquivalent = "\r"

        status = NSTextField(wrappingLabelWithString: "Only how to connect is saved — never a password or a key.")
        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor

        table = NSTableView()
        table.headerView = nil
        table.rowHeight = 22
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("m")))
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(lookOnSelected)
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        lookButton = NSButton(title: "Look Here", target: self, action: #selector(lookOnSelected))
        lookButton.isHidden = wanted.isEmpty
        let buttons = NSStackView(views: [
            NSButton(title: "Remove", target: self, action: #selector(removeSelected)),
            NSView(),
            lookButton,
            NSButton(title: "Done", target: self, action: #selector(done)),
        ])

        let stack = NSStackView(views: [title, what, row(field, connectButton), status, scroll, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 18, bottom: 16, right: 18)
        for view in stack.arrangedSubviews {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -36).isActive = true
        }
        scroll.heightAnchor.constraint(equalToConstant: 110).isActive = true

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 290),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = stack
        sheet = window
        parent.beginSheet(window)
        window.makeFirstResponder(field)
    }

    private func row(_ views: NSView...) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.spacing = 8
        return stack
    }

    // MARK: - Actions

    /// The text in the box, as the automation door sets it.
    public func paste(_ text: String) {
        field?.stringValue = text
        connectPasted()
    }

    @objc private func connectPasted() {
        let text = field.stringValue
        guard let target = SSHTarget.parse(text) else {
            say("That does not look like a way to connect. Try: ssh you@server", isError: true)
            return
        }
        say("Connecting to \(target.name)…", isError: false)
        connect?(target) { [weak self] machine, why in
            guard let self, self.sheet != nil else { return }
            guard let machine else { self.say(why, isError: true); return }
            self.rows = self.machines?() ?? []
            self.table.reloadData()
            self.field.stringValue = ""
            // What came with the connection (`you@server:/path`) is what to open; else
            // what was being looked for.
            let text = target.path ?? self.wanted
            if text.isEmpty {
                self.say("Connected to \(machine.name). Its files now open here; pasted paths are looked for there too.", isError: false)
            } else {
                self.close()
                self.lookFor?(text, machine)
            }
        }
    }

    @objc private func lookOnSelected() {
        guard !wanted.isEmpty, table.selectedRow >= 0, table.selectedRow < rows.count else { return }
        let machine = rows[table.selectedRow]
        close()
        lookFor?(wanted, machine)
    }

    @objc private func removeSelected() {
        guard table.selectedRow >= 0, table.selectedRow < rows.count else { return }
        forget?(rows[table.selectedRow])
        rows = machines?() ?? []
        table.reloadData()
    }

    @objc private func done() { close() }

    private func close() {
        guard let sheet, let parent = sheet.sheetParent else { return }
        parent.endSheet(sheet)
        self.sheet = nil
    }

    private func say(_ text: String, isError: Bool) {
        status.stringValue = text
        status.textColor = isError ? .systemRed : .secondaryLabelColor
    }

    // MARK: - The list

    public func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    public func tableView(_ t: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let machine = rows[row]
        let how = ([machine.sshHost ?? ""] + (machine.sshOptions ?? [])).joined(separator: " ")
        let whereItIs = machine.isWholeMachine ? "the whole machine" : (machine.remoteRoot ?? "")
        let label = NSTextField(labelWithString: "\(machine.name)   —   ssh \(how)   ·   \(whereItIs)")
        label.font = .systemFont(ofSize: 12)
        label.lineBreakMode = .byTruncatingMiddle
        return label
    }
}
