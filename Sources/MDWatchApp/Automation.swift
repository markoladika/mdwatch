import Foundation
import MDCore

// The automation door. Off unless the app is launched with MDWATCH_AUTOMATION=1.
//
// Each line on stdin is one `mdwatch://…` URL, handed to the same handler a clicked
// link reaches. It exists so the app can be driven without a mouse; every action it
// reaches is the one the menu item or button calls.

enum Automation {

    static var isEnabled: Bool { ProcessInfo.processInfo.environment["MDWATCH_AUTOMATION"] == "1" }

    /// Reads stdin on a background thread; delivers each URL on the main queue.
    /// Held for the life of an automated run. macOS slows an app whose window is covered
    /// (App Nap), which shows up as "the main thread answered late" although nothing in
    /// the app held it — measured as stalls that came and went with what was in front.
    private static var awake: NSObjectProtocol?

    static func listen(_ handle: @escaping (URL) -> Void) {
        guard isEnabled else { return }
        awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical],
                                                      reason: "automated run: timing is being measured")
        Thread.detachNewThread {
            while let line = readLine(strippingNewline: true) {
                let text = line.trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { continue }
                guard let url = URL(string: text) else {
                    EventLog.emit("automation.refused", ["why": "not a URL", "line": text])
                    continue
                }
                DispatchQueue.main.async { handle(url) }
            }
        }
        EventLog.emit("automation.listening")
    }

    /// `mdwatch://automation/type?text=hello` -> ("type", ["text": "hello"])
    static func parse(_ url: URL) -> (action: String, query: [String: String])? {
        guard url.scheme == "mdwatch", url.host == "automation" else { return nil }
        let action = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var query: [String: String] = [:]
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .forEach { query[$0.name] = $0.value ?? "" }
        return (action, query)
    }
}
