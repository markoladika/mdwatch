import Foundation

// One line per thing the app does, so nothing acts silently and a test can read what
// happened without looking at the window.
//
// Pure: the host supplies the sink (stderr, the unified log). One JSON object per line.

public enum EventLog {

    /// Set once by the composition root. Called on whatever thread emitted.
    public static var sink: ((String) -> Void)?

    private static let started = Date()

    /// Milliseconds since the process started — the clock every event carries.
    public static var uptimeMs: Int { Int(Date().timeIntervalSince(started) * 1000) }

    public static func emit(_ name: String, _ fields: [String: Any] = [:]) {
        guard let sink else { return }
        var object = fields
        object["e"] = name
        object["t"] = uptimeMs
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let line = String(data: data, encoding: .utf8) else { return }
        sink(line)
    }
}
