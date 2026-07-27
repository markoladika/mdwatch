import AppKit
import MDCore

// REQ-1109 — preview/source toggle, in the toolbar.
// REQ-1404 — sidebar collapse.
// REQ-1405 — compact: `.unifiedCompact` with small controls, not a chunky strip.

public protocol ToolbarActions: AnyObject {
    func toggleSidebar()
    func setEditorMode(_ mode: EditorMode)
    func zoomIn()
    func zoomOut()
    func zoomReset()
    /// REQ-1518 — flip light <-> dark from the toolbar.
    func toggleTheme()
    func openSettings()
}

public final class MainToolbar: NSObject, NSToolbarDelegate {

    /// REQ-1625 — the brand indigo-violet, resolved per appearance so it stays legible
    /// in dark mode. DESIGN.md §8 / the icon use the same hue.
    public static let brand = NSColor(name: "mdwBrand") { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.663, green: 0.604, blue: 0.910, alpha: 1)   // #A99AE8
            : NSColor(srgbRed: 0.357, green: 0.294, blue: 0.769, alpha: 1)   // #5B4BC4
    }

    private enum ID {
        static let title    = NSToolbarItem.Identifier("mdw.title")
        static let sidebar  = NSToolbarItem.Identifier("mdw.sidebar")
        static let mode     = NSToolbarItem.Identifier("mdw.mode")
        static let theme    = NSToolbarItem.Identifier("mdw.theme")
        static let zoom     = NSToolbarItem.Identifier("mdw.zoom")
        static let settings = NSToolbarItem.Identifier("mdw.settings")
    }

    public let toolbar = NSToolbar(identifier: "mdw.main")
    private weak var actions: ToolbarActions?
    private var modeControl: NSSegmentedControl?
    private var zoomLabel: NSTextField?
    private var themeItem: NSToolbarItem?
    private var titleLabel: NSTextField?

    public init(actions: ToolbarActions, initialMode: EditorMode) {
        self.actions = actions
        super.init()
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        toolbar.showsBaselineSeparator = false
        self.pendingMode = initialMode
    }

    private var pendingMode: EditorMode = .preview

    /// Keeps the control in step when the mode changes elsewhere.
    public func reflect(_ mode: EditorMode) {
        modeControl?.selectedSegment = (mode == .markdown) ? 0 : 1
    }

    /// REQ-1510 — zoom was only in the View menu, so nobody found it.
    public func reflectZoom(_ factor: Double) {
        zoomLabel?.stringValue = "\(Int((factor * 100).rounded()))%"
    }

    /// REQ-1518 — the icon shows what a click will DO, which is the convention
    /// for a mode switch: a moon when clicking takes you to dark.
    public func reflectTheme(isDark: Bool) {
        themeItem?.image = NSImage(
            systemSymbolName: isDark ? "sun.max" : "moon",
            accessibilityDescription: isDark ? "Switch to light" : "Switch to dark")
        themeItem?.toolTip = isDark ? "Switch to light" : "Switch to dark"
    }

    /// REQ-1625 — "MDWatch" in the brand colour, the document details after it in the
    /// system colour so the name still reads as the important part.
    public func reflectTitle(document: String?, detail: String?, isDirty: Bool) {
        let line = NSMutableAttributedString(
            string: "MDWatch",
            attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                         .foregroundColor: Self.brand])

        if let document {
            line.append(NSAttributedString(
                string: "  \(document)",
                attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .regular),
                             .foregroundColor: NSColor.labelColor]))
        }
        if let detail {
            line.append(NSAttributedString(
                string: "  \(detail)",
                attributes: [.font: NSFont.systemFont(ofSize: 11),
                             .foregroundColor: NSColor.secondaryLabelColor]))
        }
        if isDirty {
            line.append(NSAttributedString(
                string: " •",
                attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .bold),
                             .foregroundColor: Self.brand]))
        }
        titleLabel?.attributedStringValue = line
    }

    // MARK: - NSToolbarDelegate

    public func toolbarDefaultItemIdentifiers(_ t: NSToolbar) -> [NSToolbarItem.Identifier] {
        [ID.sidebar, ID.title, .flexibleSpace, ID.mode, .flexibleSpace,
         ID.zoom, ID.theme, ID.settings]
    }

    public func toolbarAllowedItemIdentifiers(_ t: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(t)
    }

    public func toolbar(_ t: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                        willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch id {
        case ID.title:
            let label = NSTextField(labelWithString: "MDWatch")
            label.lineBreakMode = .byTruncatingMiddle
            label.usesSingleLineMode = true
            label.maximumNumberOfLines = 1
            label.cell?.truncatesLastVisibleLine = true
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            titleLabel = label

            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "Title"
            item.view = label
            item.visibilityPriority = .low     // yields before the controls do
            return item

        case ID.sidebar:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "Sidebar"
            item.toolTip = "Show or hide the sidebar (⌘\\)"
            item.image = NSImage(systemSymbolName: "sidebar.leading",
                                 accessibilityDescription: "Toggle sidebar")
            item.target = self
            item.action = #selector(sidebarTapped)
            return item

        case ID.mode:
            // MD | Preview — REQ-1109
            let control = NSSegmentedControl(labels: ["MD", "Preview"],
                                             trackingMode: .selectOne,
                                             target: self, action: #selector(modeChanged(_:)))
            control.controlSize = .small
            control.segmentDistribution = .fit
            control.selectedSegment = (pendingMode == .markdown) ? 0 : 1
            control.setWidth(46, forSegment: 0)
            control.setWidth(64, forSegment: 1)
            modeControl = control

            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "Mode"
            item.toolTip = "Source or rendered preview"
            item.view = control
            return item

        case ID.zoom:
            // REQ-1510 — visible zoom: −  100%  +
            let out = NSButton(title: "\u{2212}", target: self, action: #selector(zoomOutTapped))
            let inn = NSButton(title: "+", target: self, action: #selector(zoomInTapped))
            [out, inn].forEach { $0.bezelStyle = .texturedRounded; $0.controlSize = .small }

            let percent = NSTextField(labelWithString: "100%")
            percent.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
            percent.textColor = .secondaryLabelColor
            percent.alignment = .center
            percent.toolTip = "Click to reset to 100% (⌘0)"
            let reset = NSClickGestureRecognizer(target: self, action: #selector(zoomResetTapped))
            percent.addGestureRecognizer(reset)
            zoomLabel = percent

            let stack = NSStackView(views: [out, percent, inn])
            stack.orientation = .horizontal
            stack.spacing = 2
            percent.widthAnchor.constraint(equalToConstant: 38).isActive = true

            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "Zoom"
            item.toolTip = "Zoom the document (⌘+ / ⌘− / ⌘0)"
            item.view = stack
            return item

        case ID.theme:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "Theme"
            item.image = NSImage(systemSymbolName: "moon", accessibilityDescription: "Theme")
            item.target = self
            item.action = #selector(themeTapped)
            themeItem = item
            return item

        case ID.settings:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "Settings"
            item.toolTip = "Settings (⌘,)"
            item.image = NSImage(systemSymbolName: "gearshape",
                                 accessibilityDescription: "Settings")
            item.target = self
            item.action = #selector(settingsTapped)
            return item

        default:
            return nil
        }
    }

    // MARK: - Actions

    @objc private func sidebarTapped()  { actions?.toggleSidebar() }
    @objc private func settingsTapped() { actions?.openSettings() }

    @objc private func themeTapped()     { actions?.toggleTheme() }
    @objc private func zoomInTapped()    { actions?.zoomIn() }
    @objc private func zoomOutTapped()   { actions?.zoomOut() }
    @objc private func zoomResetTapped() { actions?.zoomReset() }

    @objc private func modeChanged(_ sender: NSSegmentedControl) {
        actions?.setEditorMode(sender.selectedSegment == 0 ? .markdown : .preview)
    }
}
