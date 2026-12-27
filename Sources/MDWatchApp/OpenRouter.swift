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
    func open(text: String, from source: String) {
        EventLog.emit("open.route", ["source": source, "text": String(text.prefix(300))])
        var finished = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            if !finished { self?.looking?(true, text) }
        }
        resolve(text) { [weak self] outcome in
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
    func resolve(_ text: String, completion: @escaping (ResolveOutcome?) -> Void) {
        guard let query = PathInput.parse(text) else { completion(nil); return }

        // The text names a machine nothing here knows yet. If this Mac has ssh access to
        // it, that is all that is needed: it becomes a location, and the search goes on.
        if let host = query.host, !locations.all.contains(where: { $0.answers(to: host) }) {
            fs.run(deadline: 12, { [fs] in fs.sshAccess(to: host) }) { [weak self] result in
                guard let self else { return }
                guard case .success(let access?) = result else {
                    completion(ResolveOutcome(tried: ["No ssh access to \u{201C}\(host)\u{201D}. It opens once `ssh \(host)` works from Terminal without asking for a password."]))
                    return
                }
                self.locations.replaceAll(self.locations.all + [.machine(named: host, sshHost: access.sshHost, home: access.home)])
                EventLog.emit("locations.added", ["name": host, "ssh": access.sshHost])
                self.resolve(text, completion: completion)
            }
            return
        }

        let context = self.context
        let probe = ResolveProbeAdapter(fileSystem: fs)
        // Longer than a plain read: a search of another machine is allowed three seconds
        // of its own, and the rest of the strategies run before it.
        fs.run(deadline: 8, { PathResolver.resolve(query, in: context, using: probe) }) { result in
            completion((try? result.get()) ?? ResolveOutcome(tried: ["The search did not finish in time."]))
        }
    }
}
