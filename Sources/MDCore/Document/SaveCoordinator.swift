import Foundation

// REQ-102, REQ-103, REQ-1741 — the one path to disk, as a trip that can be awaited.
//
// request -> the editor's text -> is the disk still what we loaded? -> write -> tell everyone
//
// Saving is a round trip: the text lives in the web layer and arrives later. Whoever
// asked — the menu, a quit, a switch to another file — passes a completion and acts only
// when the bytes are on disk or the save has been refused.

public enum SaveOutcome: Equatable {
    case saved
    /// The disk changed since the file was loaded. Nothing was written.
    case conflict
    case failed(String)
    /// Nothing is open.
    case nothingToSave
}

public final class SaveCoordinator {

    private struct Trip {
        let url: URL
        let base: String?
        let encoding: UInt
        var completions: [(SaveOutcome) -> Void]
    }

    private let document: DocumentModel
    private var trip: Trip?

    public init(document: DocumentModel) {
        self.document = document
    }

    public var isSaving: Bool { trip != nil }

    /// Begins a save of the open document. Several requests while one is in flight share
    /// its outcome.
    public func save(then completion: ((SaveOutcome) -> Void)? = nil) {
        guard let url = document.currentURL else { completion?(.nothingToSave); return }
        if trip != nil {
            if let completion { trip?.completions.append(completion) }
            return
        }
        // The destination and the base are captured NOW. By the time the text arrives the
        // user may be looking at another file (REQ-1741).
        trip = Trip(url: url,
                    base: document.synced?.text,
                    encoding: document.synced?.encoding ?? FileContents.utf8,
                    completions: completion.map { [$0] } ?? [])
        document.onEvent?(.requestContent)
    }

    /// The editor's answer to `.requestContent`.
    public func submitContent(_ text: String) {
        guard let trip else { return }
        let fs = document.fs
        if trip.url == document.currentURL { document.textBeingWritten = text }

        enum Step { case wrote(Date?), refused(FileContents) }

        fs.run({ () throws -> Step in
            let disk = fs.exists(trip.url) ? try fs.read(trip.url) : nil
            guard Conflict.mayWrite(base: trip.base, disk: disk?.text, mine: text) else {
                return .refused(disk!)
            }
            return .wrote(try fs.write(text, encoding: trip.encoding, to: trip.url))
        }) { [weak self] result in
            guard let self else { return }
            self.trip = nil
            let stillOpen = (trip.url == self.document.currentURL)
            if stillOpen { self.document.textBeingWritten = nil }
            defer { if stillOpen { self.document.settled() } }

            let outcome: SaveOutcome
            switch result {
            case .success(.wrote(let modified)):
                if stillOpen { self.document.didSave(text, modified: modified) }
                self.document.onEvent?(.saved)
                outcome = .saved
            case .success(.refused(let theirs)):
                if stillOpen {
                    self.document.raise(Conflict(url: trip.url, theirs: theirs, reason: .changedBeforeSave))
                }
                outcome = .conflict
            case .failure(let error):
                if stillOpen { self.document.lastSentText = text }
                let why = DocumentModel.describe(error)
                self.document.onEvent?(.failed(.cannotSave(trip.url, why)))
                outcome = .failed(why)
            }
            trip.completions.forEach { $0(outcome) }
        }
    }

    /// The editor could not supply text (it is gone, or the request was dropped).
    public func abandon(_ reason: String) {
        guard let trip else { return }
        self.trip = nil
        trip.completions.forEach { $0(.failed(reason)) }
    }
}
