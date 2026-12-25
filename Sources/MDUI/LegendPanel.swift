import AppKit
import MDCore

// REQ-120 — what the marks in the sidebar mean.
//
// Four glyphs carry real meaning and none of them is self-evident. A legend is cheaper
// than teaching, and cheaper than a user guessing that ⇅ means "on a server".

public enum LegendPanel {

    private struct Entry {
        let glyph: String
        let title: String
        let detail: String
        let colour: NSColor?
    }

    private static let entries: [Entry] = [
        Entry(glyph: "↻", title: "Changed by an agent",
              detail: "Written on disk since you last opened it. The name turns purple and the row is tinted. Opening it clears the mark.",
              colour: MainToolbar.brand),
        Entry(glyph: "•", title: "Unsaved changes",
              detail: "Edits in the open document that are not on disk yet. ⌘S writes them; nothing else does.",
              colour: nil),
        Entry(glyph: "⇅", title: "On a network drive",
              detail: "The file lives on a server, not this Mac. MDWatch reconnects the drive by itself when it opens.",
              colour: nil),
        Entry(glyph: "⚠︎", title: "Cannot be reached",
              detail: "Deleted, moved, or the drive is disconnected. Nothing has been lost from your library — the reference is still there.",
              colour: .systemRed),
    ]

    public static func show(over parent: NSWindow?) {
        let alert = NSAlert()
        alert.messageText = "What the marks mean"
        alert.alertStyle = .informational

        let width: CGFloat = 380
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false

        for e in entries {
            let row = NSStackView()
            row.orientation = .horizontal
            row.alignment = .top
            row.spacing = 10

            let glyph = NSTextField(labelWithString: e.glyph)
            glyph.font = .systemFont(ofSize: 15, weight: .medium)
            glyph.textColor = e.colour ?? .labelColor
            glyph.alignment = .center
            glyph.widthAnchor.constraint(equalToConstant: 20).isActive = true

            let text = NSStackView()
            text.orientation = .vertical
            text.alignment = .leading
            text.spacing = 2

            let title = NSTextField(labelWithString: e.title)
            title.font = .systemFont(ofSize: 13, weight: .semibold)

            let detail = NSTextField(wrappingLabelWithString: e.detail)
            detail.font = .systemFont(ofSize: 11)
            detail.textColor = .secondaryLabelColor
            detail.preferredMaxLayoutWidth = width - 40

            text.addArrangedSubview(title)
            text.addArrangedSubview(detail)
            row.addArrangedSubview(glyph)
            row.addArrangedSubview(text)
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalToConstant: width).isActive = true
        }

        let container = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 0))
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        container.frame.size = stack.fittingSize
        alert.accessoryView = container
        alert.addButton(withTitle: "Done")
        alert.runModal()
    }
}
