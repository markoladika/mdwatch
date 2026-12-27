import Foundation
import MDCore
import MDPlatform

// The one door for opening.
//
// Finder, a `mdwatch://` link, the `mdw` command, a paste, ⌘K, a home-screen row and the
// Services menu all end here. Text goes in; out comes one of three things: a file to show,
// several to choose from, or nothing with a list of where it looked.

final class OpenRouter {

    private let fs: FileSystemAdapter
    private let store: ContainerStore
    private let locations: LocationStore

    /// Exactly one file is meant: show it.
    var show: ((Resolution) -> Void)?
    /// Several fit: let the user pick. Carries the text that was asked for.
    var choose: ((String, ResolveOutcome) -> Void)?
    /// Nothing fits.
    var notFound: ((String, [String]) -> Void)?
    /// Finding it is taking long enough to wonder about (true), or has ended (false).
    var looking: ((Bool, String) -> Void)?

    init(fileSystem: FileSystemAdapter, store: ContainerStore, locations: LocationStore) {
        self.fs = fileSystem
        self.store = store
        self.locations = locations
    }

    /// Opens whatever `text` means. `source` says which door it came through, for the log.
    /// `machine`: look on that saved machine only — the user's answer to "which one?".
    func open(text: String, from source: String, on machine: Location? = nil) {
        EventLog.emit("open.route", ["source": source, "text": String(text.prefix(300)), "on": machine?.name ?? ""])
        var finished = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            if !finished { self?.looking?(true, text) }
        }
        resolve(text, on: machine) { [weak self] outcome in
            guard let self else { return }
            finished = true
            self.looking?(false, text)
            guard let outcome, !outcome.matches.isEmpty else {
                EventLog.emit("open.notfound", ["text": String(text.prefix(300)), "tried": outcome?.tried ?? []])
                self.notFound?(text, outcome?.tried ?? [])
                return
            }
            if let certain = outcome.certain {
                EventLog.emit("open.resolved", ["path": certain.url.path, "via": certain.via])
                self.show?(certain)
            } else {
                EventLog.emit("open.choose", ["count": outcome.matches.count])
                self.choose?(text, outcome)
            }
        }
    }

    // MARK: - Machines

    /// Tries to reach a machine over ssh and, when it answers, saves it. The completion
    /// gets the saved machine, or nil and the reason in words.
    func connect(to target: SSHTarget, completion: @escaping (Location?, String) -> Void) {
        if let known = locations.all.first(where: { $0.answers(to: target.destination) && $0.sshHost != nil }) {
            completion(known, "")
            return
        }
        fs.run(deadline: 12, { [fs] in fs.sshAccess(to: target) }) { [weak self] result in
            guard let self else { return }
            guard case .success(let access?) = result else {
                completion(nil, "No ssh access to \u{201C}\(target.name)\u{201D}. It works here once `ssh \(target.destination)` connects from Terminal without asking for a password.")
                return
            }
            let machine = Location.machine(named: target.name, sshHost: access.sshHost, options: target.options, home: access.home)
            self.locations.replaceAll(self.locations.all + [machine])
            EventLog.emit("locations.added", ["name": machine.name, "ssh": access.sshHost])
            completion(machine, "")
        }
    }

    /// Every saved machine that can be asked over ssh.
    var machines: [Location] { locations.all.filter { $0.sshHost != nil } }

    func forget(_ machine: Location) {
        locations.replaceAll(locations.all.filter { $0.id != machine.id })
    }

    /// Everything the resolver may look in, as of now.
    var context: ResolveContext {
        ResolveContext(home: Paths.home,
                       locations: locations.all,
                       roots: SearchRoots.derive(home: Paths.home, containers: store.containers, locations: locations.all),
                       containers: store.containers)
    }

    /// For every missing path, where the file is now — when there is exactly one answer.
    func planRelocation(of missing: [String], completion: @escaping (Relocate.Plan) -> Void) {
        let context = self.context
        let probe = ResolveProbeAdapter(fileSystem: fs)
        // Generous: each file is one search, and the first asks a machine for its list.
        fs.run(deadline: 120, { Relocate.plan(missing: missing, in: context, using: probe) }) { result in
            completion((try? result.get()) ?? Relocate.Plan())
        }
    }

    /// Finds what `text` could mean, off the main thread. Nil when it is not a path at all.
    func resolve(_ text: String, on machine: Location? = nil, completion: @escaping (ResolveOutcome?) -> Void) {
        guard var query = PathInput.parse(text) else { completion(nil); return }

        // The text names a machine nothing here knows yet. If this Mac has ssh access to
        // it, that is all that is needed: it is saved, and the search goes on.
        if let host = query.host, !locations.all.contains(where: { $0.answers(to: host) }) {
            guard let target = SSHTarget.parse(host) else { completion(ResolveOutcome()); return }
            connect(to: target) { [weak self] location, why in
                guard let self, location != nil else { completion(ResolveOutcome(tried: [why])); return }
                self.resolve(text, on: machine, completion: completion)
            }
            return
        }

        if let machine { query.host = machine.name }      // the user said which machine
        let context = self.context
        let probe = ResolveProbeAdapter(fileSystem: fs)
        // Longer than a plain read: a search of another machine is allowed three seconds
        // of its own, and the rest of the strategies run before it.
        fs.run(deadline: 8, { PathResolver.resolve(query, in: context, using: probe) }) { result in
            completion((try? result.get()) ?? ResolveOutcome(tried: ["The search did not finish in time."]))
        }
    }
}
