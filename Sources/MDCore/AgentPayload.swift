import Foundation

// REQ-1601, REQ-1602, REQ-1603, REQ-1620 — what gets sent to an agent, and how.
//
// A payload carries BOTH the selection and the session's changes when both exist.
// They answer different questions — "look at this" and "here is what I just did" —
// and an instruction usually depends on both. The user decides whether the changes
// travel (REQ-1620).
//
// Platform-free and pure: `render()` is a function of the struct alone.

public struct AgentPayload: Equatable {

    public var workingDirectory: URL
    public var file: URL
    public var savedAt: Date

    /// The highlighted passage. Empty when nothing is selected.
    public var selection: String
    /// Where it is — "lines 118–124" — or "" when it could not be pinned down.
    public var selectionLocation: String

    /// Unified diff of this editing session (REQ-1618). Empty when nothing changed.
    public var changes: String
    /// One line per change, human-scannable (REQ-1616).
    public var changedLines: String
    /// "3 added, 1 removed · lines 92–96".
    public var changesLocation: String

    /// REQ-1620 — the user's choice, per send.
    public var includeChanges: Bool

    public var instruction: String

    public init(workingDirectory: URL, file: URL, savedAt: Date,
                selection: String = "", selectionLocation: String = "",
                changes: String = "", changedLines: String = "", changesLocation: String = "",
                includeChanges: Bool = true, instruction: String = "") {
        self.workingDirectory = workingDirectory
        self.file = file
        self.savedAt = savedAt
        self.selection = selection
        self.selectionLocation = selectionLocation
        self.changes = changes
        self.changedLines = changedLines
        self.changesLocation = changesLocation
        self.includeChanges = includeChanges
        self.instruction = instruction
    }

    public var hasSelection: Bool {
        !selection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    public var hasChanges: Bool {
        !changes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    /// Nothing to say — the send is refused rather than sending an empty payload.
    public var isEmpty: Bool { !hasSelection && !(hasChanges && includeChanges) }

    /// REQ-1603 — the format. Section order is fixed; the instruction is always last.
    public func render() -> String {
        var parts: [String] = []

        parts.append("""
        [MDWatch] \(file.lastPathComponent)

        **Working directory:** `\(workingDirectory.path)`
        **File:** `\(Self.relativePath(of: file, under: workingDirectory))`  (absolute: `\(file.path)`)
        **Saved:** \(Self.timestamp.string(from: savedAt))
        """)

        if hasSelection {
            let at = selectionLocation.isEmpty ? "" : " — \(selectionLocation)"
            parts.append("**Selected text**\(at)\n\n\(Self.fence(selection))")
        }

        if hasChanges && includeChanges {
            let at = changesLocation.isEmpty ? "" : " — \(changesLocation)"
            var block = "**My changes**\(at)\n\n\(Self.fence(changes))"
            if !changedLines.isEmpty {
                block += "\n\nChanged lines:\n\n\(Self.fence(changedLines))"
            }
            parts.append(block)
        }

        parts.append("**Instruction:** \(instruction)")
        return parts.joined(separator: "\n\n")
    }

    public var byteCount: Int { render().utf8.count }

    // MARK: - Helpers

    /// The working directory is stated separately because an agent's `cwd` may differ
    /// from the file's repo — the relative form is a convenience, not a guarantee.
    static func relativePath(of file: URL, under root: URL) -> String {
        let filePath = file.standardizedFileURL.path
        let rootPath = root.standardizedFileURL.path
        guard filePath.hasPrefix(rootPath + "/") else { return file.path }
        return String(filePath.dropFirst(rootPath.count + 1))
    }

    /// REQ-1603 — the content is Markdown and may hold its own fences. Use a run one
    /// longer than the longest inside it so it cannot break out.
    static func fence(_ content: String) -> String {
        var longest = 0, run = 0
        for character in content {
            if character == "`" { run += 1; longest = max(longest, run) } else { run = 0 }
        }
        let ticks = String(repeating: "`", count: max(3, longest + 1))
        return "\(ticks)\n\(content)\n\(ticks)"
    }

    static let timestamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()
}

// MARK: - Transport

public struct AgentCapabilities: Equatable {
    public let isAutomatic: Bool
    public let requiresSetup: Bool
    public init(isAutomatic: Bool, requiresSetup: Bool) {
        self.isAutomatic = isAutomatic
        self.requiresSetup = requiresSetup
    }
}

public enum SendResult: Equatable {
    case copied
    case failed(String)
}

/// REQ-1601 — one interface. `ClipboardAdapter` is the only implementation today;
/// channel (REQ-1017) and RNS (REQ-1018) slot in behind it later.
public protocol AgentPort {
    func send(_ payload: AgentPayload) -> SendResult
    var capabilities: AgentCapabilities { get }
    var isAvailable: Bool { get }
}
