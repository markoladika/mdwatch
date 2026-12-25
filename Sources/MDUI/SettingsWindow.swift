import AppKit
import MDCore

// REQ-1115, REQ-1413 — settings. Theme and autosave, reachable from ⌘, and the toolbar.

public final class SettingsWindowController: NSWindowController {

    private let settings: Settings

    public init(settings: Settings) {
        self.settings = settings

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 250),
                              styleMask: [.titled, .closable],
                              backing: .buffered, defer: false)
        window.title = "Settings"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.contentView = makeContent()
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    private func makeContent() -> NSView {
        let root = NSView()

        let themeLabel = label("Theme")
        let themePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        themePopup.translatesAutoresizingMaskIntoConstraints = false
        Theme.allCases.forEach { themePopup.addItem(withTitle: $0.displayName) }
        themePopup.selectItem(at: Theme.allCases.firstIndex(of: settings.theme) ?? 0)
        themePopup.target = self
        themePopup.action = #selector(themeChanged(_:))

        let saveLabel = label("Saving")
        let autosave = NSButton(checkboxWithTitle: "Save automatically",
                                target: self, action: #selector(autosaveChanged(_:)))
        autosave.translatesAutoresizingMaskIntoConstraints = false
        autosave.state = settings.autosaveEnabled ? .on : .off

        // REQ-103 is the default and the differentiator — say so rather than hide it.
        let hint = label("Off by default. ⌘S is the only thing that writes to disk.")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor

        // REQ-1509
        let widthLabel = label("Text width")
        let fitWidth = NSButton(checkboxWithTitle: "Use a narrow reading column",
                                target: self, action: #selector(fitWidthChanged(_:)))
        fitWidth.translatesAutoresizingMaskIntoConstraints = false
        fitWidth.state = settings.fitWidth ? .off : .on

        let widthHint = label("Text fills the window by default. A narrow column is easier on the eyes in long documents.")
        widthHint.font = .systemFont(ofSize: 11)
        widthHint.textColor = .secondaryLabelColor

        // REQ-112 — where New File writes.
        let folderLabel = label("New files")
        folderPath = label(settings.notesFolder.path)
        folderPath.font = .systemFont(ofSize: 11)
        folderPath.textColor = .secondaryLabelColor
        folderPath.lineBreakMode = .byTruncatingMiddle
        folderPath.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let choose = NSButton(title: "Choose…", target: self, action: #selector(chooseFolder))
        choose.translatesAutoresizingMaskIntoConstraints = false
        choose.bezelStyle = .rounded
        choose.controlSize = .small

        [themeLabel, themePopup, saveLabel, autosave, hint,
         widthLabel, fitWidth, widthHint,
         folderLabel, folderPath, choose].forEach(root.addSubview)

        NSLayoutConstraint.activate([
            themeLabel.topAnchor.constraint(equalTo: root.topAnchor, constant: 24),
            themeLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 24),
            themeLabel.widthAnchor.constraint(equalToConstant: 70),

            themePopup.centerYAnchor.constraint(equalTo: themeLabel.centerYAnchor),
            themePopup.leadingAnchor.constraint(equalTo: themeLabel.trailingAnchor, constant: 12),
            themePopup.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),

            saveLabel.topAnchor.constraint(equalTo: themeLabel.bottomAnchor, constant: 28),
            saveLabel.leadingAnchor.constraint(equalTo: themeLabel.leadingAnchor),
            saveLabel.widthAnchor.constraint(equalToConstant: 70),

            autosave.centerYAnchor.constraint(equalTo: saveLabel.centerYAnchor),
            autosave.leadingAnchor.constraint(equalTo: themePopup.leadingAnchor),

            hint.topAnchor.constraint(equalTo: autosave.bottomAnchor, constant: 6),
            hint.leadingAnchor.constraint(equalTo: autosave.leadingAnchor),
            hint.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),

            widthLabel.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 22),
            widthLabel.leadingAnchor.constraint(equalTo: themeLabel.leadingAnchor),
            widthLabel.widthAnchor.constraint(equalToConstant: 70),

            fitWidth.centerYAnchor.constraint(equalTo: widthLabel.centerYAnchor),
            fitWidth.leadingAnchor.constraint(equalTo: themePopup.leadingAnchor),

            widthHint.topAnchor.constraint(equalTo: fitWidth.bottomAnchor, constant: 6),
            widthHint.leadingAnchor.constraint(equalTo: fitWidth.leadingAnchor),
            widthHint.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),

            folderLabel.topAnchor.constraint(equalTo: widthHint.bottomAnchor, constant: 22),
            folderLabel.leadingAnchor.constraint(equalTo: themeLabel.leadingAnchor),
            folderLabel.widthAnchor.constraint(equalToConstant: 70),

            choose.centerYAnchor.constraint(equalTo: folderLabel.centerYAnchor),
            choose.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -24),

            folderPath.centerYAnchor.constraint(equalTo: folderLabel.centerYAnchor),
            folderPath.leadingAnchor.constraint(equalTo: themePopup.leadingAnchor),
            folderPath.trailingAnchor.constraint(equalTo: choose.leadingAnchor, constant: -10),
        ])

        return root
    }

    private func label(_ text: String) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.translatesAutoresizingMaskIntoConstraints = false
        field.lineBreakMode = .byWordWrapping
        field.maximumNumberOfLines = 2
        return field
    }

    @objc private func themeChanged(_ sender: NSPopUpButton) {
        settings.theme = Theme.allCases[sender.indexOfSelectedItem]
    }

    private var folderPath: NSTextField!

    /// REQ-112 — the folder is created lazily, when a file is first made. Choosing one
    /// here writes nothing; it only records where the next note will go.
    @objc private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Where should new Markdown files be created?"
        panel.prompt = "Use Folder"
        panel.directoryURL = settings.notesFolder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        settings.notesFolder = url
        folderPath.stringValue = url.path
    }

    @objc private func autosaveChanged(_ sender: NSButton) {
        settings.autosaveEnabled = (sender.state == .on)
    }

    @objc private func fitWidthChanged(_ sender: NSButton) {
        settings.fitWidth = (sender.state == .off)   // checkbox is "narrow column"
    }

    public func present() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
