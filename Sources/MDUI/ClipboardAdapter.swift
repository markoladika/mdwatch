import AppKit
import MDCore

// REQ-1609, REQ-1611 — the clipboard carrier.
//
// The whole implementation: render the payload and put it on the pasteboard.
// No network, no credentials, no configuration, nothing that can be misconfigured.
// Where the text goes afterwards is the user's business, not the app's.

public struct ClipboardAdapter: AgentPort {

    public init() {}

    public func send(_ payload: AgentPayload) -> SendResult {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.setString(payload.render(), forType: .string)
            ? .copied
            : .failed("Could not write to the clipboard.")
    }

    public var capabilities: AgentCapabilities {
        .init(isAutomatic: false, requiresSetup: false)
    }

    /// Always. That is the point of this carrier.
    public var isAvailable: Bool { true }
}
