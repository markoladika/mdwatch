import Foundation

// A tracked file is no longer where the container says. Where did it go?
//
// Folders get renamed and moved; the container still holds the old path and shows the row
// as missing. This asks the resolver for a file with the same name in a folder of the
// same name, and re-points the row only when exactly one such file exists. Two candidates
// is a question for the user, not a guess: re-pointing to the wrong copy would silently
// show them a different document.

public enum Relocate {

    public struct Plan: Equatable {
        /// Old path -> where the file is now.
        public var moves: [String: String] = [:]
        /// Old paths with no single obvious new home, and how many candidates each had.
        public var undecided: [String: Int] = [:]

        public init(moves: [String: String] = [:], undecided: [String: Int] = [:]) {
            self.moves = moves; self.undecided = undecided
        }
    }

    /// What to look for: the file's name within its folder's name — `plans/APP.md`.
    /// Enough to tell it from other files called APP.md, little enough to survive the
    /// folders above it being renamed.
    public static func query(for path: String) -> PathQuery? {
        let parts = path.split(separator: "/").map(String.init)
        guard let name = parts.last else { return nil }
        return PathQuery(path: parts.count >= 2 ? parts[parts.count - 2] + "/" + name : name)
    }

    /// The new home, when the search found exactly one file matching both parts.
    public static func decide(_ path: String, outcome: ResolveOutcome) -> (new: URL?, candidates: Int) {
        let wanted = query(for: path)?.components.count ?? 1
        let full = outcome.matches.filter { $0.matched >= wanted && $0.url.path != path }
        return (full.count == 1 ? full[0].url : nil, full.count)
    }

    /// Looks for every missing path. Blocks: the resolver asks disks and machines.
    public static func plan(missing: [String], in context: ResolveContext, using probe: ResolveProbe) -> Plan {
        var plan = Plan()
        // The containers still list the old paths; searching them would "find" the file
        // exactly where it is not.
        var elsewhere = context
        elsewhere.containers = []
        for path in missing {
            guard let query = query(for: path) else { continue }
            let found = decide(path, outcome: PathResolver.resolve(query, in: elsewhere, using: probe))
            if let new = found.new { plan.moves[path] = new.path } else { plan.undecided[path] = found.candidates }
        }
        return plan
    }
}

public extension ContainerStore {

    /// Re-points every listed path, in every container that holds it. A container that
    /// already lists the new path simply loses the old one.
    @discardableResult
    func repoint(_ moves: [String: String]) -> Int {
        var changed = 0
        for container in containers {
            for (old, new) in moves where container.paths.contains(old) {
                if container.paths.contains(new) {
                    remove(URL.file(old), from: container.id)
                } else {
                    replacePath(URL.file(old), with: URL.file(new), in: container.id)
                }
                changed += 1
            }
        }
        return changed
    }

    /// Drops the listed paths from every container. Nothing on disk is touched (REQ-106).
    @discardableResult
    func removeEverywhere(_ paths: Set<String>) -> Int {
        var removed = 0
        for container in containers {
            for path in container.paths where paths.contains(path) {
                remove(URL.file(path), from: container.id)
                removed += 1
            }
        }
        return removed
    }
}
