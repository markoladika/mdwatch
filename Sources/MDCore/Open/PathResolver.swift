import Foundation

// Where is the file this text means?
//
// A list of strategies, tried in order. The early ones are exact and stop the search when
// they hit; the later ones search and may return several candidates for the user to pick
// from. Adding a new kind of place to look is adding a strategy here — nothing else moves.
//
// Everything that asks a disk or a machine goes through `ResolveProbe`, which blocks: call
// `resolve` off the main thread (FileSystemPort.run). With a fake probe it is plain logic.

/// What the resolver may ask the outside world. Every call blocks.
public protocol ResolveProbe {
    func exists(_ url: URL) -> Bool
    /// Files on that machine whose path contains `fragment`.
    func find(_ fragment: String, in location: Location) -> [URL]
    /// Files on this Mac with exactly this name.
    func spotlight(named name: String) -> [URL]
}

public struct ResolveContext {
    public var home: URL
    public var locations: [Location]
    /// Folders on this Mac under which a path fragment is tried directly.
    public var roots: [URL]
    public var containers: [Container]

    public init(home: URL, locations: [Location], roots: [URL], containers: [Container]) {
        self.home = home; self.locations = locations; self.roots = roots; self.containers = containers
    }
}

public struct Resolution: Equatable {
    public let url: URL
    public let line: Int?
    /// Which strategy found it — shown to the user, and logged.
    public let via: String
    /// How many trailing parts of the path match what was asked for.
    public let matched: Int

    public init(url: URL, line: Int? = nil, via: String = "", matched: Int = 0) {
        self.url = url; self.line = line; self.via = via; self.matched = matched
    }
}

public struct ResolveOutcome: Equatable {
    /// Best first.
    public var matches: [Resolution] = []
    /// What was looked at, in words, for when nothing is found.
    public var tried: [String] = []

    public init(matches: [Resolution] = [], tried: [String] = []) {
        self.matches = matches; self.tried = tried
    }

    /// The one file that is certainly meant, if there is exactly one such.
    public var certain: Resolution? {
        guard let first = matches.first else { return nil }
        if matches.count == 1 { return first }
        return matches[1].matched < first.matched ? first : nil
    }
}

public enum PathResolver {

    public static func resolve(_ query: PathQuery, in context: ResolveContext, using probe: ResolveProbe) -> ResolveOutcome {
        var outcome = ResolveOutcome()
        let wanted = query.components
        guard !wanted.isEmpty else { return outcome }

        func add(_ url: URL, via: String) {
            // Only what this app shows. A link naming any other file finds nothing — a
            // pasted or clicked path is never a way to open `/etc/hosts`.
            guard FileTypes.isSupported(url) else { return }
            guard !outcome.matches.contains(where: { $0.url == url }) else { return }
            outcome.matches.append(Resolution(url: url, line: query.line, via: via,
                                              matched: trailingMatch(url.pathComponents.filter { $0 != "/" }, wanted)))
        }
        func exact(_ url: URL, via: String) -> Bool {
            outcome.tried.append(url.path)
            guard probe.exists(url) else { return false }
            add(url, via: via)
            return true
        }
        let named = context.locations.filter { location in query.host.map(location.answers(to:)) ?? true }

        // 1 · Exactly what it says — unless it names another machine.
        if query.isAbsolute, query.host == nil, exact(URL.file(query.path), via: "path") { return outcome }

        // 2 · Home: this Mac's, then each machine's own.
        if query.isHome {
            let rest = String(query.path.dropFirst(query.path == "~" ? 1 : 2))
            if query.host == nil, exact(context.home.appendingPathComponent(rest), via: "home") { return outcome }
            for location in named {
                guard let remoteHome = location.remoteHome,
                      let local = location.localPath(forRemote: remoteHome + "/" + rest) else { continue }
                if exact(URL.file(local), via: location.name) { return outcome }
            }
        }

        // 3 · A path as another machine names it. Every machine that has it is offered:
        // the same path on two machines is two files, and which one is meant is the
        // user's to say.
        if query.isAbsolute {
            for location in named {
                guard let local = location.localPath(forRemote: query.path) else { continue }
                _ = exact(URL.file(local), via: location.name)
            }
            if !outcome.matches.isEmpty { return outcome }
        }

        // 4 · The path, or its tail, directly under a known folder. Longest tail first.
        if query.host == nil {
            for start in 0..<wanted.count {
                let tail = wanted[start...]
                // A bare file name under a root is a coincidence, not a match — unless that is all there is.
                if tail.count == 1 && wanted.count > 1 { break }
                for root in context.roots {
                    let candidate = tail.reduce(root) { $0.appendingPathComponent($1) }
                    if probe.exists(candidate) { add(candidate, via: "under " + root.lastPathComponent) }
                }
                if !outcome.matches.isEmpty { break }
            }
            outcome.tried.append(contentsOf: context.roots.map { $0.path + "/…" })
        }

        // 5 · Files already tracked.
        if query.host == nil {
            // Not the loosest tier (letters scattered anywhere along the path): that is
            // useful while typing in the panel, and noise when resolving something pasted.
            for match in QuickOpen.search(query.path, in: context.containers, limit: 12) where match.score >= 300 {
                add(match.url, via: match.container)
            }
        }

        // Everything asked for has been matched by something close at hand: that is the
        // answer. Searching the index and other machines as well would only make the
        // common case wait — and wait longest when a machine is unreachable.
        if outcome.matches.contains(where: { $0.matched == wanted.count }) {
            outcome.matches.sort(by: better)
            return outcome
        }

        // Only a fragment or a name is left to go on.
        let fragment = wanted.suffix(4).joined(separator: "/")
        let name = wanted[wanted.count - 1]

        // 6 · This Mac, by file name.
        if query.host == nil, FileTypes.isSupported(URL.file(name)) {
            outcome.tried.append("Spotlight: " + name)
            for url in probe.spotlight(named: name) { add(url, via: "this Mac") }
        }

        // 7 · Each machine that can be asked.
        for location in named where location.sshHost != nil {
            outcome.tried.append(location.name + ": " + fragment)
            var found = probe.find(fragment, in: location)
            if found.isEmpty, fragment != name { found = probe.find(name, in: location) }
            for url in found { add(url, via: location.name) }
        }

        outcome.matches.sort(by: better)
        return outcome
    }

    /// More of the asked-for path matched wins; then the shorter path.
    private static func better(_ a: Resolution, _ b: Resolution) -> Bool {
        if a.matched != b.matched { return a.matched > b.matched }
        if a.url.path.count != b.url.path.count { return a.url.path.count < b.url.path.count }
        return a.url.path < b.url.path
    }

    /// How many parts, counted from the end, are the same (case ignored).
    static func trailingMatch(_ path: [String], _ wanted: [String]) -> Int {
        var count = 0
        for (a, b) in zip(path.reversed(), wanted.reversed()) {
            guard a.caseInsensitiveCompare(b) == .orderedSame else { break }
            count += 1
        }
        return count
    }
}

public extension Location {
    /// `/home/marko` for a remote root of `/home/marko/dev` — where `~` points on that machine.
    var remoteHome: String? {
        if let home { return home }
        guard let parts = remoteRoot?.split(separator: "/"), parts.count >= 2,
              ["home", "Users"].contains(String(parts[0])) else { return nil }
        return "/" + parts[0] + "/" + parts[1]
    }
}
