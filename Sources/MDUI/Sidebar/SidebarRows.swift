import AppKit
import MDCore

// How one sidebar row is drawn. Reads cached state only — this runs for every visible row
// on every repaint, so it must never ask the disk (REQ-1720).

enum SidebarRows {

    static func cell(for item: Any, store: ContainerStore, status: FileStatus, settings: Settings) -> NSView {
        let cell = NSTableCellView()

        // REQ-1624 — one line, always. Two labels so the folder gives up its width before
        // the file name does, and neither ever wraps.
        let name = label(size: 12, truncation: .byTruncatingMiddle)
        let location = label(size: 11, truncation: .byTruncatingTail)
        location.textColor = .tertiaryLabelColor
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
            location.firstBaselineAnchor.constraint(equalTo: name.firstBaselineAnchor),
        ])

        switch item {
        case let node as ContainerNode:
            let container = store.container(node.id)
            name.stringValue = (container?.name ?? "").uppercased()
            name.font = .systemFont(ofSize: 10, weight: .semibold)
            name.textColor = .secondaryLabelColor
            name.toolTip = container?.name

        case let node as ActionNode:
            name.textColor = .tertiaryLabelColor
            switch node.kind {
            case .createFile:
                name.stringValue = "+ Create File"
                name.toolTip = "Make a new Markdown file in \(settings.notesFolder.path)"
            case .addFile:
                name.stringValue = "+ Add File"
            }

        case let node as FileNode:
            fill(name: name, location: location, for: node, store: store, status: status)

        default:
            break
        }
        return cell
    }

    private static func fill(name: NSTextField, location: NSTextField, for node: FileNode,
                             store: ContainerStore, status: FileStatus) {
        let missing = status.isMissing(node.url)
        let remote = VolumePath.isOnAVolume(node.url)
        let badge = status.badge(for: node.url)

        // REQ-108 — a glyph as well as colour, never colour alone (REQ-1304).
        var marker = "", tip = node.url.path
        switch badge {
        case .unsaved:
            marker = " •"
            tip = "Unsaved changes — \(node.url.path)"
        case .refreshed:
            marker = " ↻"
            tip = "Changed on disk since you last opened it — \(node.url.path)"
        case nil:
            if missing { tip = "Not reachable right now — \(node.url.path)" }
            else if remote { tip = "On another drive or machine — \(node.url.path)" }
        }

        // REQ-1761 — a leading glyph says where the file lives before you click it:
        // ⚠︎ unreachable, ⇅ on another drive or machine, nothing for local.
        let place = missing ? "⚠︎ " : (remote ? "⇅ " : "")
        name.stringValue = place + node.url.lastPathComponent + marker
        name.toolTip = tip

        // REQ-1721 — a file an agent changed takes the brand colour.
        if missing { name.textColor = .systemRed }
        else if badge == .refreshed { name.textColor = MainToolbar.brand }
        else { name.textColor = .labelColor }

        // REQ-1617 — which folder this file is in.
        location.stringValue = store.locationLabel(for: node.url, in: node.containerID)
        location.toolTip = node.url.deletingLastPathComponent().path
    }

    /// Single line, never wrapping — the sidebar is narrow and rows are fixed height.
    private static func label(size: CGFloat, truncation: NSLineBreakMode) -> NSTextField {
        let field = NSTextField(labelWithString: "")
        field.translatesAutoresizingMaskIntoConstraints = false
        field.font = .systemFont(ofSize: size)
        field.lineBreakMode = truncation
        field.usesSingleLineMode = true
        field.maximumNumberOfLines = 1
        field.cell?.truncatesLastVisibleLine = true
        return field
    }
}

/// REQ-1722b — a faint wash across the whole row when an agent has changed the file. A
/// name is easy to miss when scanning twenty rows; a band of colour is not.
final class ChangedRowView: NSTableRowView {
    var isChanged = false

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        guard isChanged, !isSelected else { return }
        MainToolbar.brandWash.setFill()
        // Inset so the tint reads as a marker on the row, not as a second selection.
        bounds.insetBy(dx: 4, dy: 1).fill()
    }
}
