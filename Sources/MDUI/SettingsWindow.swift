import AppKit
import MDCore

// REQ-1115, REQ-1413 — settings, reachable from ⌘, and the toolbar. One grid: a label on
// the left, the control and its explanation on the right.

public final class SettingsWindowController: NSWindowController {

    private let settings: Settings
    private let locations: LocationStore
    private let testLocation: (Location, @escaping (String) -> Void) -> Void
    private var folderPath: NSTextField!
    private var machines: NSTextField!
    private lazy var locationsEditor = LocationsEditor(store: locations, test: testLocation)

    public init(settings: Settings, locations: LocationStore,
                testLocation: @escaping (Location, @escaping (String) -> Void) -> Void) {
        self.settings = settings
        self.locations = locations
        self.testLocation = testLocation
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 420),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Settings"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.contentView = makeContent()
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    private func makeContent() -> NSView {
        let theme = NSPopUpButton(frame: .zero, pullsDown: false)
        Theme.allCases.forEach { theme.addItem(withTitle: $0.displayName) }
        theme.selectItem(at: Theme.allCases.firstIndex(of: settings.theme) ?? 0)
        theme.target = self
        theme.action = #selector(themeChanged(_:))

        let autosave = NSButton(checkboxWithTitle: "Save automatically", target: self, action: #selector(autosaveChanged(_:)))
        autosave.state = settings.autosaveEnabled ? .on : .off

        let narrow = NSButton(checkboxWithTitle: "Use a narrow reading column", target: self, action: #selector(fitWidthChanged(_:)))
        narrow.state = settings.fitWidth ? .off : .on

        folderPath = hint(settings.notesFolder.path)
        folderPath.lineBreakMode = .byTruncatingMiddle
        let choose = NSButton(title: "Choose…", target: self, action: #selector(chooseFolder))
        choose.controlSize = .small

        let placement = NSPopUpButton(frame: .zero, pullsDown: false)
        PlacementPolicy.allCases.forEach { placement.addItem(withTitle: $0.displayName) }
        placement.selectItem(at: PlacementPolicy.allCases.firstIndex(of: settings.placement) ?? 0)
        placement.target = self
        placement.action = #selector(placementChanged(_:))

        let bind = NSButton(checkboxWithTitle: "A new container always takes files from its folder",
                            target: self, action: #selector(bindChanged(_:)))
        bind.state = settings.bindNewContainers ? .on : .off

        machines = hint("")
        refreshMachines()
        let edit = NSButton(title: "Edit…", target: self, action: #selector(editLocations))
        edit.controlSize = .small
        locations.onChange = { [weak self, previous = locations.onChange] in
            previous?()
            self?.refreshMachines()
        }

        let grid = NSGridView(views: [
            [label("Theme"), theme],
            [label("Saving"), stack(autosave, hint("Off by default: ⌘S is the only thing that writes. A save changes only the lines you changed."))],
            [label("Text width"), stack(narrow, hint("Text fills the window by default."))],
            [label("New files"), stack(row(folderPath, choose), hint("⌘N makes a file beside the one that is open; with nothing open, here."))],
            [label("Opening a file"), stack(placement, bind,
                                           hint("For a file from a folder MDWatch has not seen. The pin on a container switches “always” per container."))],
            [label("Other machines"), stack(row(machines, edit),
                                            hint("So a path written on another machine opens here, and its files are read over ssh."))],
        ])
        grid.translatesAutoresizingMaskIntoConstraints = false
        grid.rowSpacing = 16
        grid.columnSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline

        let root = NSView()
        root.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: root.topAnchor, constant: 22),
            grid.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            grid.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            grid.bottomAnchor.constraint(lessThanOrEqualTo: root.bottomAnchor, constant: -22),
        ])
        return root
    }

    // MARK: - Pieces

    private func label(_ text: String) -> NSTextField {
        NSTextField(labelWithString: text)
    }

    private func hint(_ text: String) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: text)
        field.font = .systemFont(ofSize: 11)
        field.textColor = .secondaryLabelColor
        field.preferredMaxLayoutWidth = 350
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    private func stack(_ views: NSView...) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 5
        return stack
    }

    private func row(_ views: NSView...) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing = 8
        return stack
    }

    private func refreshMachines() {
        let all = locations.all
        machines.stringValue = all.isEmpty ? "None yet — one appears when a network drive is used"
            : all.map { $0.name + ($0.sshHost == nil ? " (drive only)" : " (ssh)") }.joined(separator: ", ")
    }

    // MARK: - Actions

    @objc private func themeChanged(_ sender: NSPopUpButton) {
        settings.theme = Theme.allCases[sender.indexOfSelectedItem]
    }

    @objc private func autosaveChanged(_ sender: NSButton) { settings.autosaveEnabled = (sender.state == .on) }

    @objc private func fitWidthChanged(_ sender: NSButton) { settings.fitWidth = (sender.state == .off) }

    @objc private func placementChanged(_ sender: NSPopUpButton) {
        settings.placement = PlacementPolicy.allCases[sender.indexOfSelectedItem]
    }

    @objc private func bindChanged(_ sender: NSButton) { settings.bindNewContainers = (sender.state == .on) }

    @objc private func editLocations() {
        guard let window else { return }
        locationsEditor.present(over: window)
    }

    /// REQ-112 — choosing a folder writes nothing; it records where the next note will go.
    @objc private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Where should new Markdown files be created when nothing is open?"
        panel.prompt = "Use Folder"
        panel.directoryURL = settings.notesFolder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        settings.notesFolder = url
        folderPath.stringValue = url.path
    }

    public func present() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
