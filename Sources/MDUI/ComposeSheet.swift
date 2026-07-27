import AppKit
import MDCore

// REQ-1608 — the compose sheet.
//
// Shows what will be sent BEFORE it leaves the app (REQ-1011), which is the whole
// auditable-boundary promise made concrete. The user writes an instruction, sees the
// exact text, and copies it.

public final class ComposeSheetController: NSWindowController, NSTextViewDelegate {

    private let payloadBase: AgentPayload
    private let port: AgentPort

    private var instructionView: NSTextView!
    private var includeChangesBox: NSButton!
    private var previewView: NSTextView!
    private var byteLabel: NSTextField!
    private var copyButton: NSButton!

    private var payload: AgentPayload {
        var p = payloadBase
        p.instruction = instructionView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        p.includeChanges = (includeChangesBox?.state ?? .on) == .on   // REQ-1620
        return p
    }

    public init(payload: AgentPayload, port: AgentPort) {
        self.payloadBase = payload
        self.port = port

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 560),
                              styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Send to Agent"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.contentView = makeContent()
        window.minSize = NSSize(width: 520, height: 420)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    // MARK: - Layout

    private func makeContent() -> NSView {
        let root = NSView()

        let heading = NSTextField(labelWithString: headingText())
        heading.font = .systemFont(ofSize: 12, weight: .medium)
        heading.lineBreakMode = .byTruncatingMiddle
        heading.translatesAutoresizingMaskIntoConstraints = false

        // REQ-1620 — the changes travel unless the user says otherwise.
        includeChangesBox = NSButton(checkboxWithTitle: includeChangesTitle(),
                                     target: self, action: #selector(includeChanged))
        includeChangesBox.translatesAutoresizingMaskIntoConstraints = false
        includeChangesBox.state = payloadBase.includeChanges ? .on : .off
        includeChangesBox.isHidden = !payloadBase.hasChanges
        includeChangesBox.toolTip = "Send the lines you edited in this file, alongside your instruction"

        let instructionLabel = sectionLabel("What should the agent do?")
        instructionView = NSTextView()
        instructionView.font = .systemFont(ofSize: 13)
        instructionView.delegate = self
        instructionView.isRichText = false
        instructionView.textContainerInset = NSSize(width: 6, height: 6)
        let instructionScroll = scroll(instructionView)

        let previewLabel = sectionLabel("This is exactly what will be copied")
        previewView = NSTextView()
        previewView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        previewView.isEditable = false
        previewView.textContainerInset = NSSize(width: 6, height: 6)
        let previewScroll = scroll(previewView)

        byteLabel = NSTextField(labelWithString: "")
        byteLabel.font = .systemFont(ofSize: 11)
        byteLabel.textColor = .secondaryLabelColor
        byteLabel.translatesAutoresizingMaskIntoConstraints = false

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelTapped))
        cancel.keyEquivalent = "\u{1b}"                       // Esc
        cancel.translatesAutoresizingMaskIntoConstraints = false

        copyButton = NSButton(title: "Copy for Agent", target: self, action: #selector(copyTapped))
        copyButton.keyEquivalent = "\r"                       // ⌘↩ via the default button
        copyButton.translatesAutoresizingMaskIntoConstraints = false

        [heading, includeChangesBox, instructionLabel, instructionScroll,
         previewLabel, previewScroll, byteLabel, cancel, copyButton].forEach(root.addSubview)

        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: root.topAnchor, constant: 18),
            heading.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            heading.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            includeChangesBox.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 10),
            includeChangesBox.leadingAnchor.constraint(equalTo: heading.leadingAnchor),

            instructionLabel.topAnchor.constraint(
                equalTo: payloadBase.hasChanges ? includeChangesBox.bottomAnchor : heading.bottomAnchor,
                constant: 14),
            instructionLabel.leadingAnchor.constraint(equalTo: heading.leadingAnchor),

            instructionScroll.topAnchor.constraint(equalTo: instructionLabel.bottomAnchor, constant: 6),
            instructionScroll.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            instructionScroll.trailingAnchor.constraint(equalTo: heading.trailingAnchor),
            instructionScroll.heightAnchor.constraint(equalToConstant: 80),

            previewLabel.topAnchor.constraint(equalTo: instructionScroll.bottomAnchor, constant: 16),
            previewLabel.leadingAnchor.constraint(equalTo: heading.leadingAnchor),

            previewScroll.topAnchor.constraint(equalTo: previewLabel.bottomAnchor, constant: 6),
            previewScroll.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            previewScroll.trailingAnchor.constraint(equalTo: heading.trailingAnchor),
            previewScroll.bottomAnchor.constraint(equalTo: copyButton.topAnchor, constant: -14),

            byteLabel.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            byteLabel.centerYAnchor.constraint(equalTo: copyButton.centerYAnchor),

            copyButton.trailingAnchor.constraint(equalTo: heading.trailingAnchor),
            copyButton.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -18),
            cancel.trailingAnchor.constraint(equalTo: copyButton.leadingAnchor, constant: -8),
            cancel.centerYAnchor.constraint(equalTo: copyButton.centerYAnchor),
        ])

        refresh()
        return root
    }

    private func headingText() -> String {
        var bits: [String] = []
        if payloadBase.hasSelection {
            bits.append("selection" + (payloadBase.selectionLocation.isEmpty
                                       ? "" : " (\(payloadBase.selectionLocation))"))
        }
        if payloadBase.hasChanges {
            bits.append("changes" + (payloadBase.changesLocation.isEmpty
                                     ? "" : " (\(payloadBase.changesLocation))"))
        }
        return "\(payloadBase.file.lastPathComponent) — " + bits.joined(separator: " + ")
    }

    private func includeChangesTitle() -> String {
        payloadBase.changesLocation.isEmpty
            ? "Include my changes"
            : "Include my changes — \(payloadBase.changesLocation)"
    }

    @objc private func includeChanged() { refresh() }

    private func sectionLabel(_ text: String) -> NSTextField {
        let field = NSTextField(labelWithString: text)
        field.font = .systemFont(ofSize: 11, weight: .semibold)
        field.textColor = .secondaryLabelColor
        field.translatesAutoresizingMaskIntoConstraints = false
        return field
    }

    private func scroll(_ documentView: NSView) -> NSScrollView {
        let s = NSScrollView()
        s.hasVerticalScroller = true
        s.borderType = .bezelBorder
        s.documentView = documentView
        s.translatesAutoresizingMaskIntoConstraints = false
        if let text = documentView as? NSTextView {
            text.autoresizingMask = [.width]
            text.isVerticallyResizable = true
            text.textContainer?.widthTracksTextView = true
        }
        return s
    }

    // MARK: - State

    public func textDidChange(_ notification: Notification) { refresh() }

    private func refresh() {
        let rendered = payload.render()
        previewView.string = rendered

        let bytes = rendered.utf8.count
        let kb = Double(bytes) / 1024
        byteLabel.stringValue = bytes > 8192                     // REQ-1606
            ? String(format: "%.1f KB — large for a terminal paste", kb)
            : (bytes > 1024 ? String(format: "%.1f KB", kb) : "\(bytes) bytes")
        byteLabel.textColor = bytes > 8192 ? .systemOrange : .secondaryLabelColor

        // REQ-1608 — an instruction is the point; without one there is nothing to ask.
        copyButton.isEnabled = !payload.instruction.isEmpty
    }

    // MARK: - Actions

    @objc private func copyTapped() {
        switch port.send(payload) {
        case .copied:
            copyButton.title = "Copied ✓"
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.dismiss()
            }
        case .failed(let message):
            let alert = NSAlert()
            alert.messageText = "Could not copy"
            alert.informativeText = message
            alert.runModal()
        }
    }

    @objc private func cancelTapped() { dismiss() }

    private func dismiss() {
        guard let window, let parent = window.sheetParent else { window?.close(); return }
        parent.endSheet(window)
    }

    public func present(in parent: NSWindow) {
        guard let window else { return }
        parent.beginSheet(window)
        window.makeFirstResponder(instructionView)
    }
}
