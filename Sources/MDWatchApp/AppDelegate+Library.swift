import AppKit
import MDCore
import MDBridge
import MDUI

// Looking after the library: rows whose file is no longer where the container says.

extension AppDelegate {

    /// Every tracked path the monitor currently reports as not there.
    var missingPaths: [String] {
        var seen = Set<String>()
        return store.containers.flatMap(\.paths)
            .filter { status.isMissing(URL.file($0)) && seen.insert($0).inserted }
    }

    /// File > Find Moved Files. Re-points each missing row whose file now exists in exactly
    /// one other place; says how many it could not place, and never guesses between two.
    @objc func findMovedFiles() {
        let missing = missingPaths
        guard !missing.isEmpty else {
            show(Banner(.info, "No tracked file is missing.", hideAfterMs: 4000), as: .none)
            return
        }
        show(Banner(.progress, "Looking for \(missing.count) moved file\(missing.count == 1 ? "" : "s")…"), as: .none)

        router.planRelocation(of: missing) { [weak self] plan in
            guard let self else { return }
            let open = self.document.currentURL?.path
            self.store.repoint(plan.moves)
            plan.moves.keys.forEach { self.status.forget(URL.file($0)) }
            self.sidebar.reload()
            // The open document moved with its row.
            if let open, let new = plan.moves[open] {
                self.document.close()
                self.previousSelection = nil
                self.selectDocument(URL.file(new))
                self.sidebar.mark(URL.file(new))
            }

            let found = plan.moves.count, left = plan.undecided.count
            let several = plan.undecided.values.filter { $0 > 1 }.count
            var text = found == 0 ? "None of the \(missing.count) missing files was found in one clear place."
                                  : "Found \(found) of \(missing.count) moved file\(missing.count == 1 ? "" : "s") and re-pointed \(found == 1 ? "it" : "them")."
            if left > 0, found > 0 { text += " \(left) left as \(left == 1 ? "it is" : "they are")" }
            if several > 0 { text += (found > 0 ? ": " : " ") + "\(several) \(several == 1 ? "exists" : "exist") in more than one place — open the one you mean with ⌘K." }
            else if left > 0, found > 0 { text += "." }
            let notice = Banner(.info, text, actions: [.init("dismiss", "OK")])
            // If the open document is being reopened at its new place, loading it clears
            // the strip — so the result is shown once it has loaded.
            if let open, plan.moves[open] != nil { self.noticeAfterLoad = notice } else { self.show(notice, as: .none) }
            EventLog.emit("library.relocated", ["moved": plan.moves, "undecided": plan.undecided])
        }
    }

    /// File > Remove Missing Files…
    @objc func removeMissingFiles() { removeMissing(confirmed: false) }

    func removeMissing(confirmed: Bool) {
        let missing = Set(missingPaths)
        guard !missing.isEmpty else {
            show(Banner(.info, "No tracked file is missing.", hideAfterMs: 4000), as: .none)
            return
        }
        if !confirmed {
            let alert = NSAlert()
            alert.messageText = "Remove \(missing.count) missing file\(missing.count == 1 ? "" : "s") from your containers?"
            alert.informativeText = "Only the rows are removed. Nothing on any disk is deleted, and a file on a drive that is merely disconnected counts as missing too."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Remove")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        let removed = store.removeEverywhere(missing)
        missing.forEach { status.forget(URL.file($0)) }
        sidebar.reload()
        show(Banner(.info, "Removed \(removed) missing row\(removed == 1 ? "" : "s"). No file was deleted.", hideAfterMs: 5000), as: .none)
        EventLog.emit("library.removedMissing", ["rows": removed])
    }
}
