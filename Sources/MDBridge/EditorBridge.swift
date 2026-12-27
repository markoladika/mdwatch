import Foundation
import WebKit
import MDCore

// REQ-701, REQ-703 — the WKWebView transport, and nothing else.
//
// Split out of EditorViewController (main.swift:96), which previously mixed transport
// with the document rules that now live in MDCore.DocumentModel.
//
// This is the macOS half of the host<->web contract. When REQ-705 removes the
// `window.webkit` hard-coding from the web layer, only this file changes on the Swift side.

/// Messages the web layer sends us. Mirrors `post({type: ...})` in index.html.
public enum EditorMessage {
    case ready
    case dirty
    /// The buffer matches what was loaded — an edit was undone.
    case clean
    case content(String)
    /// REQ-1605/1612 — what would be sent to an agent: a selection, or the diff.
    case agentContext(selection: String, selectionLocation: String,
                      changes: String, changedLines: String, changesLocation: String)
    /// REQ-1614 — the selection bubble was clicked.
    case sendToAgentRequested
    /// REQ-118 — a click on the home screen.
    case home(action: String, path: String)
    /// REQ-123 — ⌘S pressed while the editor had focus.
    case saveRequested
    /// A button on the status strip was pressed.
    case banner(action: String)
    /// A link in the document was clicked. What it points at is for the host to decide.
    case link(href: String)
    /// The change view: another version was picked (`pick`, with its id), or it closed.
    case changes(action: String, id: String)
    /// A shortcut the editor received that belongs to the host: back, forward, …
    case command(String)
}

/// The status strip above the document: loading, cannot-read, conflict. Never modal.
public struct Banner: Equatable {
    public enum Kind: String { case progress, info, error, conflict }
    public struct Action: Equatable {
        public let id: String
        public let title: String
        public let primary: Bool
        public init(_ id: String, _ title: String, primary: Bool = false) {
            self.id = id; self.title = title; self.primary = primary
        }
    }
    public let kind: Kind
    public let text: String
    public var actions: [Action] = []
    /// What a conflict's "Show Diff" compares the editor's text against.
    public var theirs: String?
    public var hideAfterMs: Int?
    /// An earlier text of the document. The strip adds how much differs from it.
    public var since: String?

    public init(_ kind: Kind, _ text: String, actions: [Action] = [],
                theirs: String? = nil, hideAfterMs: Int? = nil, since: String? = nil) {
        self.kind = kind; self.text = text; self.actions = actions
        self.theirs = theirs; self.hideAfterMs = hideAfterMs; self.since = since
    }
}

/// The web view, with one addition: a Markdown file dragged onto it is a request to OPEN
/// that file, not content for the page. Left to itself a web view would try to navigate
/// to a dropped file, or insert it into the document being edited.
final class DropWebView: WKWebView {

    var onFilesDropped: (([URL]) -> Void)?

    private func documents(in info: NSDraggingInfo) -> [URL] {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                       options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return FileTypes.filter(urls)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        documents(in: sender).isEmpty ? super.draggingEntered(sender) : .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        documents(in: sender).isEmpty ? super.draggingUpdated(sender) : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let dropped = documents(in: sender)
        guard !dropped.isEmpty else { return super.performDragOperation(sender) }   // an image, text: the editor's
        onFilesDropped?(dropped)
        return true
    }
}

public final class EditorBridge: NSObject, WKScriptMessageHandler, WKNavigationDelegate {

    /// Contract version. Bump when the message shape changes (REQ-703).
    public static let contractVersion = 1

    private static let handlerName = "bridge"

    public let webView: WKWebView
    public var onMessage: ((EditorMessage) -> Void)?
    /// Markdown files were dragged onto the document area or the home screen.
    public var onFilesDropped: (([URL]) -> Void)?
    /// The web layer's answer to `automationReport(id)`. Used only by the automation door.
    public var onAutomationReport: (([String: Any]) -> Void)?

    private var isReady = false
    private var pending: [String] = []

    public init(resourceURL: URL) {
        let config = WKWebViewConfiguration()
        let controller = WKUserContentController()
        config.userContentController = controller
        let view = DropWebView(frame: .zero, configuration: config)
        webView = view

        super.init()

        view.onFilesDropped = { [weak self] in self?.onFilesDropped?($0) }
        controller.add(self, name: Self.handlerName)
        webView.navigationDelegate = self
        // REQ-305 — read access confined to the bundled Resources directory.
        webView.loadFileURL(resourceURL.appendingPathComponent("index.html"),
                            allowingReadAccessTo: resourceURL)
    }

    // MARK: - Web -> Swift

    public func userContentController(_ controller: WKUserContentController,
                                      didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let type = body["type"] as? String else { return }

        switch type {
        case "ready":
            isReady = true
            pending.forEach(evaluate)
            pending.removeAll()
            onMessage?(.ready)
        case "dirty":
            onMessage?(.dirty)
        case "clean":
            onMessage?(.clean)
        case "saveContent":
            onMessage?(.content(body["markdown"] as? String ?? ""))
        case "agentContext":
            onMessage?(.agentContext(
                selection:         body["selection"] as? String ?? "",
                selectionLocation: body["selectionLocation"] as? String ?? "",
                changes:           body["changes"] as? String ?? "",
                changedLines:      body["changedLines"] as? String ?? "",
                changesLocation:   body["changesLocation"] as? String ?? ""))
        case "sendToAgent":
            onMessage?(.sendToAgentRequested)
        case "saveRequested":
            onMessage?(.saveRequested)
        case "banner":
            onMessage?(.banner(action: body["action"] as? String ?? ""))
        case "link":
            onMessage?(.link(href: body["href"] as? String ?? ""))
        case "changes":
            onMessage?(.changes(action: body["action"] as? String ?? "", id: body["id"] as? String ?? ""))
        case "command":
            onMessage?(.command(body["name"] as? String ?? ""))
        case "automationReport":
            onAutomationReport?(body)
        case "home":
            // REQ-118 — a click on the home screen.
            onMessage?(.home(action: body["action"] as? String ?? "",
                             path:   body["path"] as? String ?? ""))
        case "debug":
            FileHandle.standardError.write(
                ("[web] " + (body["msg"] as? String ?? "") + "\n").data(using: .utf8)!)
        default:
            break
        }
    }

    // MARK: - Swift -> Web

    public func load(_ markdown: String) {
        send("loadDoc(\(Self.jsString(markdown)))")
    }

    public func clear() {
        send("clearDoc()")
    }

    /// REQ-118 — fill the home screen. The web layer has no filesystem, so everything
    /// it shows is pushed from here.
    public func setHome(_ json: String) {
        send("setHome(\(Self.jsString(json)))")
    }

    /// Asks the editor for its text. The answer arrives as `.content`.
    public func requestContent() {
        send("requestSave()")
    }

    /// Scrolls a 1-based line of the file into view.
    public func revealLine(_ line: Int) { send("revealLine(\(line))") }

    /// Puts the cursor in the document, ready to type.
    public func focusDocument() { send("focusDocument()") }

    /// The bytes are on disk: the editor may now treat that text as saved.
    public func saveCommitted() { send("saveCommitted()") }

    /// The save wrote nothing: the editor's text is exactly as unsaved as before.
    public func saveRejected() { send("saveRejected()") }

    /// Shows the status strip, or hides it when `banner` is nil.
    public func setBanner(_ banner: Banner?) {
        guard let banner else { send("setBanner(null)"); return }
        var payload: [String: Any] = [
            "kind": banner.kind.rawValue,
            "text": banner.text,
            "actions": banner.actions.map { ["id": $0.id, "title": $0.title, "primary": $0.primary] },
        ]
        if let theirs = banner.theirs { payload["theirs"] = theirs }
        if let ms = banner.hideAfterMs { payload["hideAfter"] = ms }
        if let since = banner.since { payload["since"] = since }
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return }
        send("setBanner(\(Self.jsString(json)))")
    }

    /// Lays the change view over the document. `json`: the versions to choose from and
    /// the text of the one to compare with (see web/changes.js).
    public func showChanges(_ json: String) { send("showChanges(\(Self.jsString(json)))") }

    public func showFind() { send("showFind()") }
    public func findStep(back: Bool) { send("findStep(\(back))") }

    /// Scrolls to the heading a link's `#name` means.
    public func revealAnchor(_ name: String) { send("revealAnchor(\(Self.jsString(name)))") }

    /// REQ-1109 — switch between rendered preview and Markdown source.
    /// Dirty state and content are preserved across the switch.
    public func setMode(_ mode: EditorMode) {
        send("setMode(\(Self.jsString(mode.rawValue)))")
    }

    /// REQ-1605/1612 — request the selection or change block. Answer arrives as
    /// `.agentContext`.
    public func requestAgentContext() {
        send("postAgentContext()")
    }

    /// REQ-1506 — scale the document and the source view together.
    public func setZoom(_ factor: Double) {
        send("setZoom(\(factor))")
    }

    /// REQ-1509 — reading column vs full width.
    public func setFitWidth(_ on: Bool) {
        send("setFitWidth(\(on))")
    }

    /// REQ-1413 — apply a theme.
    public func setTheme(_ theme: Theme, systemIsDark: Bool) {
        send("setTheme(\(Self.jsString(theme.rawValue)), \(systemIsDark))")
    }

    /// Runs one of the web layer's automation functions. Used only by the automation door.
    public func automation(_ function: String, _ argument: String) {
        send("\(function)(\(Self.jsString(argument)))")
    }

    // MARK: - Internals

    private func send(_ js: String) {
        if isReady { evaluate(js) } else { pending.append(js) }
    }

    private func evaluate(_ js: String) {
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    /// JSON-encodes a Swift string into a JS string literal, so quotes, newlines and
    /// unicode survive the hop intact.
    private static func jsString(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value]),
              let array = String(data: data, encoding: .utf8) else { return "\"\"" }
        return "\(array)[0]"
    }
}
