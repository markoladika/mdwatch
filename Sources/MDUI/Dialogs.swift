import AppKit
import MDCore
import UniformTypeIdentifiers

// REQ-704 + REQ-115 — DialogPort, backed by AppKit.
//
// Lives in MDUI rather than MDPlatform because it is UI: MDPlatform stays
// Foundation-only so it ports cleanly.
//
// REQ-115: uses allowedContentTypes, not the allowedFileTypes deprecated in macOS 12
// (was main.swift:285).

public struct DialogAdapter: DialogPort {

    public init() {}

    /// REQ-1750 — one directory, for importing a folder of agents.
    public func pickFolder(prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = prompt
        panel.prompt = "Import"
        return panel.runModal() == .OK ? panel.url : nil
    }

    public func pickFiles(allowedExtensions: [String]) -> [URL] {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = allowedExtensions.compactMap {
            UTType(filenameExtension: $0)
        }
        return panel.runModal() == .OK ? panel.urls : []
    }

    public func presentError(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "MDWatch"
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.runModal()
    }
}

/// REQ-110 — the three-way prompt shown before unsaved work would be lost.
public enum DiscardPrompt {

    public enum Choice: String { case save, discard, cancel }

    /// One answer given in advance, used once. Set only by the automation door, which
    /// cannot press a button in a modal alert.
    public static var scripted: Choice?

    public static func ask(fileName: String) -> Choice {
        if let answer = scripted { scripted = nil; return answer }
        let alert = NSAlert()
        alert.messageText = "Save changes to \(fileName)?"
        alert.informativeText = "Your changes will be lost if you don't save them."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Discard")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:  return .save
        case .alertSecondButtonReturn: return .discard
        default:                       return .cancel
        }
    }
}
