import AppKit
import MDCore
import MDPlatform
import MDBridge
import MDUI

// Reading what agents write: what changed since the file was last seen, finding words in
// the document and across the library, following links between files, going back.

extension AppDelegate: NSMenuItemValidation {

    // MARK: - What changed

    /// The text now in the editor is recorded as the file's newest version. When it differs
    /// from the one seen before — an agent rewrote the file — the strip offers the changes.
    /// `quiet`: something else is already being said about this file.
    func remember(_ text: String, origin: FileVersion.Origin, quiet: Bool = false) {
        guard let url = document.currentURL else { return }
        let store = versionStore, now = Date()
        fs.run({ store.record(text, origin: origin, at: now, of: url) }) { [weak self] result in
            guard let self, url == self.document.currentURL, case .success(let recorded) = result else { return }
            self.versions = recorded.all
            guard origin != .you, !quiet, let last = recorded.previous, last.text != text,
                  self.strip == .none || self.strip == .changed else { return }
            let name = url.lastPathComponent
            let lead = origin == .disk
                ? "Reloaded: \(name) changed on disk."
                : "\(name) changed since you last saw it (\(Self.when(last.seen)))."
            self.show(Banner(.info, lead,
                             actions: [.init("dismiss", "OK"), .init("showChanges", "Show Changes", primary: true)],
                             hideAfterMs: origin == .disk ? 15_000 : nil, since: last.text), as: .changed)
            EventLog.emit("doc.changed-since-seen", ["path": url.path, "origin": origin.rawValue])
        }
    }

    /// View > Show Changes: the document against the version before the newest.
    @objc func showChangesAction() {
        presentChanges(against: VersionHistory.previous(in: versions))
    }

    func presentChanges(against base: FileVersion?) {
        guard let url = document.currentURL else { return }
        // The newest version is the document itself; the ones before it can be compared with.
        let earlier = versions.dropFirst().map { ["id": $0.id, "label": Self.label($0)] }
        let payload: [String: Any] = ["name": url.lastPathComponent, "versions": earlier,
                                      "baseId": base?.id ?? "", "base": base.map { $0.text as Any } ?? NSNull()]
        guard let data = try? JSONSerialization.data(withJSONObject: payload),
              let json = String(data: data, encoding: .utf8) else { return }
        if strip == .changed { show(nil, as: .none) }
        bridge.showChanges(json)
        EventLog.emit("changes.shown", ["path": url.path, "versions": versions.count, "base": base?.origin.rawValue ?? ""])
    }

    func changesAction(_ action: String, _ id: String) {
        guard action == "pick", let version = versions.first(where: { $0.id == id }) else { return }
        presentChanges(against: version)
    }

    private static let moment: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return f
    }()

    private static func when(_ date: Date) -> String { moment.string(from: date) }

    private static func label(_ version: FileVersion) -> String {
        let what: String
        switch version.origin {
        case .opened: what = "as opened"
        case .disk:   what = "changed on disk"
        case .you:    what = "saved by you"
        }
        return when(version.seen) + " · " + what
    }

    // MARK: - Find

    @objc func findAction()         { bridge.showFind() }
    @objc func findNextAction()     { bridge.findStep(back: false) }
    @objc func findPreviousAction() { bridge.findStep(back: true) }

    /// The lines in the library's files that contain `query`: every tracked file and the
    /// greyed files beside them.
    func searchLibrary(_ query: String, completion: @escaping ([SearchHit]) -> Void) {
        guard query.trimmingCharacters(in: .whitespacesAndNewlines).count >= ContentSearch.shortestQuery else {
            completion([])
            return
        }
        var seen = Set<String>()
        let urls = (store.containers.flatMap(\.urls)
                    + store.containers.flatMap { sidebar.neighbours(of: $0.id) }
                    + [document.currentURL].compactMap { $0 })
            .filter { seen.insert($0.path).inserted }
        fs.run(deadline: 10, { [fs] in fs.search(query, in: urls, limit: 60) }) { result in
            let hits = (try? result.get()) ?? []
            EventLog.emit("search.done", ["files": urls.count, "hits": hits.count])
            completion(hits)
        }
    }

    // MARK: - Links

    /// A link in the document was clicked.
    func followLink(_ href: String) {
        guard let link = DocLink.parse(href, from: document.currentURL) else { return }
        switch link {
        case .anchor(let name):
            EventLog.emit("link.followed", ["href": href, "as": "anchor"])
            bridge.revealAnchor(name)
        case .web(let url), .other(let url):
            EventLog.emit("link.followed", ["href": href, "as": "system"])
            // Another app comes forward for this — never during a background run.
            if !Foreground.isBackground { NSWorkspace.shared.open(url) }
        case .file(let exact, let asWritten, let anchor):
            EventLog.emit("link.followed", ["href": href, "as": "file"])
            pendingAnchor = anchor
            // The file the link names, read from this document's folder. When nothing is
            // there, the link's own words go through the open route, which searches.
            router.resolve(exact) { [weak self] outcome in
                guard let self else { return }
                if let certain = outcome?.certain {
                    EventLog.emit("open.route", ["source": "doclink", "text": certain.url.path])
                    self.show(certain)
                } else {
                    self.router.open(text: asWritten, from: "doclink")
                }
            }
        }
    }

    // MARK: - Back and forward

    @objc func goBack() {
        // From the home screen, "back" is the document that was last showing.
        if document.currentURL == nil, let last = history.entries.indices.contains(history.position)
            ? history.entries[history.position] : nil {
            historyMove = history
            show(Resolution(url: last, via: "history"))
            return
        }
        move { $0.back() }
    }

    @objc func goForward() { move { $0.forward() } }

    private func move(_ step: (inout NavigationHistory) -> URL?) {
        var next = history
        guard let url = step(&next) else { return }
        EventLog.emit("history.move", ["path": url.path])
        historyMove = next
        show(Resolution(url: url, via: "history"))
    }

    /// A shortcut that reached the editor instead of the menu.
    func perform(command: String) {
        switch command {
        case "back":        goBack()
        case "forward":     goForward()
        case "showChanges": showChangesAction()
        case "searchFiles": showQuickOpen()
        default:            break
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(goBack):
            return history.canGoBack || (document.currentURL == nil && history.position >= 0)
        case #selector(goForward):
            return history.canGoForward
        case #selector(showChangesAction), #selector(findAction), #selector(findNextAction), #selector(findPreviousAction):
            return document.currentURL != nil
        default:
            return true
        }
    }
}
