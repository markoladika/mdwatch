import AppKit
import MDCore
import MDBridge

// REQ-701 — the editor pane, reduced to a view.
//
// Everything that decides *what should happen* — dirty state, saving, external
// change — now lives in MDCore.DocumentModel. This class only hosts the web view
// and relays messages. It is transitional: REQ-1201 moves the UI to the web layer.

public final class EditorViewController: NSViewController {

    private let bridge: EditorBridge
    private let document: DocumentModel
    private let saver: SaveCoordinator
    /// A button on the status strip was pressed.
    public var onBannerAction: ((String) -> Void)?

    /// REQ-1605/1612 — the web layer's answer to `requestAgentContext()`.
    public var onAgentContext: ((AgentPayload) -> Void)?
    /// REQ-1614 — the user clicked the selection bubble.
    public var onSendRequested: (() -> Void)?
    /// REQ-123 — ⌘S arrived in the web layer, which is the only place it arrives.
    public var onSaveRequested: (() -> Void)?
    /// A link in the document was clicked.
    public var onLink: ((String) -> Void)?
    /// The change view asked for another version (`pick`, id) or closed.
    public var onChangesAction: ((String, String) -> Void)?
    /// A host shortcut arrived in the web layer: back, forward, showChanges, searchFiles.
    public var onCommand: ((String) -> Void)?
    /// REQ-118 — a click on the home screen: an action name, and a path for `open`.
    public var onHomeAction: ((String, String) -> Void)?

    public init(bridge: EditorBridge, document: DocumentModel, saver: SaveCoordinator) {
        self.bridge = bridge
        self.document = document
        self.saver = saver
        super.init(nibName: nil, bundle: nil)

        bridge.onMessage = { [weak self] message in
            guard let self else { return }
            switch message {
            case .ready:            break
            case .dirty:            self.document.markDirty()
            case .clean:            self.document.markClean()
            case .content(let md):  self.saver.submitContent(md)
            case .banner(let action): self.onBannerAction?(action)
            case .agentContext(let selection, let selectionLocation,
                               let changes, let changedLines, let changesLocation):
                // Paths are filled in by the composition root, which owns them.
                var payload = AgentPayload(workingDirectory: URL(fileURLWithPath: "/", isDirectory: true),
                                           file: URL.file("/"),
                                           savedAt: Date())
                payload.selection = selection
                payload.selectionLocation = selectionLocation
                payload.changes = changes
                payload.changedLines = changedLines
                payload.changesLocation = changesLocation
                self.onAgentContext?(payload)
            case .sendToAgentRequested:
                self.onSendRequested?()
            case .home(let action, let path):
                self.onHomeAction?(action, path)
            case .saveRequested:
                self.onSaveRequested?()
            case .link(let href):
                self.onLink?(href)
            case .changes(let action, let id):
                self.onChangesAction?(action, id)
            case .command(let name):
                self.onCommand?(name)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    public override func loadView() {
        view = bridge.webView
    }

    // MARK: - Driven by the composition root

    public func load(_ markdown: String) { bridge.load(markdown) }
    public func clear()                  { bridge.clear() }
    /// REQ-1740 — ask the web layer for its text. The answer arrives as `.content`
    /// and only then does anything reach disk.
    public func requestContent()         { bridge.requestContent() }
    public func setHome(_ json: String)  { bridge.setHome(json) }
    public func setBanner(_ banner: Banner?) { bridge.setBanner(banner) }
    public func saveCommitted()          { bridge.saveCommitted() }
    public func revealLine(_ line: Int)  { bridge.revealLine(line) }
    public func focusDocument()          { bridge.focusDocument() }
    public func saveRejected()           { bridge.saveRejected() }
    public func requestAgentContext()    { bridge.requestAgentContext() }
}
