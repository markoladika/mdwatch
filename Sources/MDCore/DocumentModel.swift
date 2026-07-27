import Foundation

// REQ-702 — the document's rules, with zero platform imports.
//
// Owns: what is open, whether it is dirty, when it saves, and what happens when
// something else changes the file underneath us.
//
// Implements REQ-102, REQ-103, REQ-110, REQ-111, REQ-203, REQ-204.

/// Things the host must react to. The model never touches UI itself.
public enum DocumentEvent: Equatable {
    /// Push this content into the editor.
    case load(String)
    /// Clear the editor — nothing is open.
    case clear
    /// The file changed on disk and has been reloaded (REQ-204).
    /// `discardedUnsavedEdits` is true when the user had unsaved work that is now gone.
    case reloadedFromDisk(String, discardedUnsavedEdits: Bool)
    /// Ask the editor for its current text; the host replies via `submitContent(_:)`.
    case requestContent
    /// The file was written successfully.
    case saved
    /// Something failed. Message is user-facing (REQ-1306).
    case failed(String)
    /// Dirty state changed — refresh the title or tab marker.
    case dirtyChanged(Bool)
}

/// REQ-1621 — who last wrote the open file. "External" covers agents, other editors
/// and anything else — MDWatch cannot know which, and should not pretend to.
public enum LastWriter: Equatable {
    case unknown        // just opened; the mtime is all we know
    case you            // saved from MDWatch
    case external       // changed on disk while we had it open
}

/// What the user is trying to do when they might lose unsaved work (REQ-110).
public enum DiscardIntent {
    case switchDocument
    case closeWindow
    case quit
}

public final class DocumentModel {

    // MARK: Injected

    private let fs: FileSystemPort
    private let watcher: WatcherPort

    /// Emitted to the host. Set by the composition root.
    public var onEvent: ((DocumentEvent) -> Void)?

    /// REQ-911 — when autosave is on, REQ-110's guard is suppressed because
    /// there is nothing to lose.
    public var autosaveEnabled: Bool = false

    // MARK: State

    public private(set) var currentURL: URL?
    public private(set) var isDirty: Bool = false {
        didSet { if oldValue != isDirty { onEvent?(.dirtyChanged(isDirty)) } }
    }

    /// REQ-1621 — when the open file was last written, and by whom as far as we can tell.
    public private(set) var lastModified: Date?
    public private(set) var lastWriter: LastWriter = .unknown

    /// The last content we know is on disk. Used to tell our own writes apart
    /// from someone else's (REQ-203).
    private var lastSyncedContent: String?

    public init(fileSystem: FileSystemPort, watcher: WatcherPort) {
        self.fs = fileSystem
        self.watcher = watcher
    }

    // MARK: Opening and closing

    public func open(_ url: URL) {
        watcher.stop()
        currentURL = url
        isDirty = false

        do {
            let contents = try fs.read(url)
            lastSyncedContent = contents
            lastModified = fs.modificationDate(url)
            lastWriter = .unknown
            onEvent?(.load(contents))
            watcher.watch(url) { [weak self] in self?.handleExternalChange() }
        } catch {
            lastSyncedContent = nil
            onEvent?(.clear)
            onEvent?(.failed("Cannot read file:\n\(url.path)"))
        }
    }

    public func close() {
        watcher.stop()
        currentURL = nil
        isDirty = false
        lastSyncedContent = nil
        lastModified = nil
        lastWriter = .unknown
        onEvent?(.clear)
    }

    // MARK: Editing

    /// The editor reported a user edit.
    public func markDirty() {
        guard currentURL != nil else { return }
        isDirty = true
    }

    /// The editor reported the buffer matches what was loaded — the edit was undone.
    /// Without this, typing a character and deleting it would still prompt on navigation.
    public func markClean() {
        guard currentURL != nil else { return }
        isDirty = false
    }

    // MARK: Saving — REQ-102, REQ-103

    /// Begin a save. Nothing is written until `submitContent(_:)` supplies the text.
    /// This is the ONLY path to disk (REQ-103).
    public func save() {
        guard currentURL != nil else { return }
        onEvent?(.requestContent)
    }

    /// The editor's answer to `.requestContent`. Writes atomically.
    public func submitContent(_ markdown: String) {
        guard let url = currentURL else { return }
        do {
            try fs.writeAtomically(markdown, to: url)
            lastSyncedContent = markdown   // REQ-203 — so the watcher ignores our own write
            isDirty = false
            lastModified = fs.modificationDate(url) ?? Date()
            lastWriter = .you                                   // REQ-1621
            onEvent?(.saved)
        } catch {
            onEvent?(.failed("Save failed:\n\(error.localizedDescription)"))
        }
    }

    // MARK: External change — REQ-204, REQ-111

    /// Disk always wins. Reload unconditionally and tell the user (REQ-204).
    private func handleExternalChange() {
        guard let url = currentURL else { return }
        guard let disk = try? fs.read(url) else { return }

        // Our own write, or a no-op. REQ-203.
        if disk == lastSyncedContent { return }

        let discarded = isDirty
        lastSyncedContent = disk
        isDirty = false
        lastModified = fs.modificationDate(url) ?? Date()
        lastWriter = .external                                  // REQ-1621
        onEvent?(.reloadedFromDisk(disk, discardedUnsavedEdits: discarded))
    }

    // MARK: Unsaved-work guard — REQ-110

    /// True when the user can navigate away without losing anything.
    ///
    /// Guards USER-initiated navigation only. External writes are governed by
    /// REQ-204, which discards unsaved edits by design.
    public func canDiscard(for intent: DiscardIntent) -> Bool {
        _ = intent
        if autosaveEnabled { return true }
        return !isDirty
    }
}
