import Foundation

// Principle P4 — "conflicts surface, never silently resolve".
//
// A conflict is the disk holding text that is neither what was loaded nor what the user
// has. It is data, not a dialog: the host shows it and the user picks a side.

public struct Conflict: Equatable {

    public enum Reason: Equatable {
        /// Someone wrote the file while the user had unsaved edits.
        case changedWhileEditing
        /// A save found the disk different from what was loaded, and wrote nothing.
        case changedBeforeSave
    }

    public let url: URL
    /// What is on disk now.
    public let theirs: FileContents
    public let reason: Reason

    public init(url: URL, theirs: FileContents, reason: Reason) {
        self.url = url
        self.theirs = theirs
        self.reason = reason
    }

    /// The decision a save makes immediately before writing.
    ///
    /// - Parameters:
    ///   - base: what was loaded or last saved. Nil when the file was not read (a new file).
    ///   - disk: what is there now. Nil when the file does not exist.
    ///   - mine: what is about to be written.
    public static func mayWrite(base: String?, disk: String?, mine: String) -> Bool {
        guard let disk else { return true }          // nothing there to overwrite
        if disk == mine { return true }              // already what we want
        guard let base else { return false }         // a file appeared where there was none
        return disk == base                          // untouched since we read it
    }
}
