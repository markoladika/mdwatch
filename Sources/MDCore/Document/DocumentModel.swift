import Foundation

// REQ-702 — the document's rules, with zero platform imports.
//
// Owns: what is open, whether it has unsaved edits, and what happens when something else
// changes the file underneath. Saving is SaveCoordinator's job (Document/SaveCoordinator).

/// Things the host must react to. The model never touches UI itself.
public enum DocumentEvent: Equatable {
    /// A read has started; show that something is happening.
    case loading(URL)
    /// Push this content into the editor.
    case load(String)
    /// Clear the editor — nothing is open.
    case clear
    /// The file changed on disk, there were no unsaved edits, and it has been reloaded.
    case reloadedFromDisk(String)
    /// The file changed on disk and the user's edits differ from it. Nothing was
    /// discarded and nothing was written; the user decides (principle P4).
    case conflict(Conflict)
    /// The conflict was resolved one way or the other.
    case conflictCleared
    /// Ask the editor for its current text; the host replies via `submitContent(_:)`.
    case requestContent
    case saved
    case failed(DocumentFailure)
    /// Dirty state changed — refresh the title or tab marker.
    case dirtyChanged(Bool)
}

public enum DocumentFailure: Equatable {
    case cannotRead(URL, String)
    case cannotSave(URL, String)
}

/// REQ-1621 — who last wrote the open file. "External" covers agents, other editors
/// and anything else — MDWatch cannot know which, and should not pretend to.
public enum LastWriter: Equatable {
    case unknown        // just opened; the mtime is all we know
    case you            // saved from MDWatch
    case external       // changed on disk while we had it open
}

public final class DocumentModel {

    let fs: FileSystemPort

    /// Emitted to the host. Set by the composition root.
    public var onEvent: ((DocumentEvent) -> Void)?

    public private(set) var currentURL: URL?
    public private(set) var isDirty: Bool = false {
        didSet { if oldValue != isDirty { onEvent?(.dirtyChanged(isDirty)) } }
    }

    /// REQ-1621 — when the open file was last written, and by whom as far as we can tell.
    public internal(set) var lastModified: Date?
    public internal(set) var lastWriter: LastWriter = .unknown

    /// The text we last read from, or wrote to, the open file. Everything that asks
    /// "did someone else change it?" compares against this (REQ-203).
    public internal(set) var synced: FileContents?

    /// Set while the disk and the editor disagree and the user has not chosen.
    public internal(set) var conflict: Conflict?

    /// The text of the last save that did not report success. If the disk later turns out
    /// to hold it, that save landed late.
    var lastSentText: String?

    /// Text a save is writing right now. A change notice that matches it is our own
    /// write arriving, not someone else's (REQ-125).
    var textBeingWritten: String?

    public init(fileSystem: FileSystemPort) {
        self.fs = fileSystem
    }

    // MARK: Opening and closing

    public func open(_ url: URL) {
        currentURL = url
        isDirty = false
        synced = nil
        conflict = nil
        onEvent?(.loading(url))

        // REQ-131 — never on the main thread, and never without a deadline.
        fs.run({ [fs] in try fs.read(url) }) { [weak self] result in
            guard let self else { return }
            // The user may have moved on while a dead volume timed out.
            guard url == self.currentURL else { return }
            switch result {
            case .success(let contents):
                self.epoch += 1
                self.synced = contents
                self.lastModified = contents.modified
                self.lastWriter = .unknown
                self.onEvent?(.load(contents.text))
            case .failure(let error):
                self.onEvent?(.failed(.cannotRead(url, Self.describe(error))))
            }
        }
    }

    public func close() {
        currentURL = nil
        isDirty = false
        synced = nil
        conflict = nil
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
    public func markClean() {
        guard currentURL != nil else { return }
        isDirty = false
    }

    // MARK: External change — P4: disk is the truth, conflicts surface

    /// Something reported that the open file may have changed. Reads it and decides.
    public func diskChanged() {
        guard let url = currentURL else { return }
        let asked = epoch
        fs.run({ [fs] in try fs.read(url) }) { [weak self] result in
            guard let self, url == self.currentURL else { return }
            // The read took a while, and in that while this app saved or reloaded. What
            // came back may be the text from BEFORE that — acting on it would put old
            // text back over new. Ask again instead.
            guard asked == self.epoch, self.textBeingWritten == nil else {
                self.recheckWhenSettled = true
                if self.textBeingWritten == nil { self.settled() }
                return
            }
            guard case .success(let disk) = result else { return }   // gone or unreadable: the sidebar says so
            self.reconcile(with: disk)
        }
    }

    /// Bumped whenever what we hold as "on disk" changes: a load, a save, a reload.
    private var epoch = 0
    private var recheckWhenSettled = false

    /// A save has ended, one way or another. A change notice that arrived during it gets
    /// its answer now.
    func settled() {
        guard recheckWhenSettled else { return }
        recheckWhenSettled = false
        diskChanged()
    }

    func reconcile(with disk: FileContents) {
        // Our own write, or a no-op touch (REQ-203, REQ-125).
        if disk.text == synced?.text || disk.text == textBeingWritten { return }

        // A save that was reported as failed because it did not answer in time, and then
        // landed after all. The disk holds exactly what was sent: that is a save, not
        // someone else's change — and certainly not a conflict with our own text.
        if let sent = lastSentText, disk.text == sent {
            lastSentText = nil
            didSave(sent, modified: disk.modified)
            onEvent?(.saved)
            return
        }

        lastModified = disk.modified ?? Date()
        lastWriter = .external

        guard isDirty else {
            epoch += 1
            synced = disk
            onEvent?(.reloadedFromDisk(disk.text))
            return
        }
        raise(Conflict(url: currentURL!, theirs: disk, reason: .changedWhileEditing))
    }

    func raise(_ conflict: Conflict) {
        self.conflict = conflict
        onEvent?(.conflict(conflict))
    }

    /// The user chose the disk's version: load it, drop the edits.
    public func takeTheirs() {
        guard let conflict, conflict.url == currentURL else { return }
        self.conflict = nil
        epoch += 1
        synced = conflict.theirs
        isDirty = false
        onEvent?(.conflictCleared)
        onEvent?(.reloadedFromDisk(conflict.theirs.text))
    }

    /// The user chose their own text: the disk's version becomes the base, so the next
    /// save overwrites it knowingly.
    public func keepMine() {
        guard let conflict, conflict.url == currentURL else { return }
        self.conflict = nil
        synced = conflict.theirs
        onEvent?(.conflictCleared)
    }

    // MARK: Used by SaveCoordinator

    func didSave(_ text: String, modified: Date?) {
        epoch += 1
        lastSentText = nil
        synced = FileContents(text: text, modified: modified, encoding: synced?.encoding ?? FileContents.utf8)
        lastModified = modified ?? Date()
        lastWriter = .you
        isDirty = false
    }

    static func describe(_ error: Error) -> String {
        switch error {
        case FileSystemError.timedOut:          return "The file did not answer in time. Its drive may be slow or disconnected."
        case FileSystemError.busy:              return "The drive is not answering."
        case FileSystemError.unreadable(let m): return m
        case FileSystemError.remote(let m):     return m
        default:                                return error.localizedDescription
        }
    }
}
