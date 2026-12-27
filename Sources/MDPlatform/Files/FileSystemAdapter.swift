import Foundation
import MDCore

// FileSystemPort for this Mac: picks the transport for each path, falls back when a
// machine cannot be reached, and keeps blocking work off the main thread.

public final class FileSystemAdapter: FileSystemPort {

    private let local = LocalTransport()
    let controlDirectory: URL
    private let lock = NSLock()
    private var locations: [Location] = []
    private var remotes: [String: SSHTransport] = [:]
    /// Hosts that did not answer, and when to try them again.
    private var unreachableUntil: [String: Date] = [:]
    /// Each remote machine's Markdown files, as last listed (see `find`).
    private var remoteIndex: [String: (paths: [String], fetched: Date)] = [:]
    private var refreshing: Set<String> = []

    private let work = DispatchQueue(label: "app.mdwatch.files", qos: .userInitiated, attributes: .concurrent)
    /// Calls that passed their deadline and have still not returned. Each holds a thread.
    private var stuck = 0
    private static let maxStuck = 12
    private static let retryUnreachableAfter: TimeInterval = 20

    public init(controlDirectory: URL = Paths.controlSockets) {
        self.controlDirectory = controlDirectory
    }

    /// Called on the main thread whenever the user's locations change.
    public func setLocations(_ locations: [Location]) {
        lock.lock(); defer { lock.unlock() }
        self.locations = locations
    }

    // MARK: - Routing

    private struct Route {
        let transport: FileTransport
        let path: String
        let host: String?
    }

    /// The preferred way to `path`, and whether it is a remote machine.
    private func route(_ path: String) -> Route {
        lock.lock(); defer { lock.unlock() }
        let owner = locations.filter { $0.holds(local: path) }
            .max { $0.localRoot.count < $1.localRoot.count }
        guard let owner, let host = owner.sshHost, !host.isEmpty,
              let remote = owner.remotePath(forLocal: path),
              (unreachableUntil[host] ?? .distantPast) < Date() else {
            return Route(transport: local, path: path, host: nil)
        }
        let transport = remotes[host] ?? SSHTransport(host: host, options: owner.sshOptions ?? [], controlDirectory: controlDirectory)
        remotes[host] = transport
        return Route(transport: transport, path: remote, host: host)
    }

    /// Runs `body` on the preferred transport; if that machine cannot be reached, says so
    /// once and uses the local path (the mount) instead.
    private func via<T>(_ url: URL, _ body: (FileTransport, String) throws -> T) throws -> T {
        dispatchPrecondition(condition: .notOnQueue(.main))
        let route = route(url.path)
        do {
            return try body(route.transport, route.path)
        } catch let failure as SSHTransport.Unreachable {
            guard let host = route.host else { throw failure }
            markUnreachable(host, failure.detail)
            return try body(local, url.path)
        }
    }

    private func markUnreachable(_ host: String, _ detail: String) {
        lock.lock()
        unreachableUntil[host] = Date().addingTimeInterval(Self.retryUnreachableAfter)
        lock.unlock()
        EventLog.emit("transport.fallback", ["host": host, "detail": detail])
    }

    /// The extra ssh arguments saved for a host.
    func sshOptions(for host: String) -> [String] {
        lock.lock(); defer { lock.unlock() }
        return locations.first { $0.sshHost == host }?.sshOptions ?? []
    }

    /// The path as its machine names it, when it is reached over ssh.
    func remotePath(for url: URL) -> String? {
        let r = route(url.path)
        return r.host == nil ? nil : r.path
    }

    /// Which pass a file belongs to when many are checked together. Files reached the
    /// same way are checked in one call; a way that hangs holds up only its own files.
    public func transportKey(for url: URL) -> String {
        if let host = route(url.path).host { return "ssh:" + host }
        return VolumePath.root(for: url) ?? "local"
    }

    // MARK: - FileSystemPort

    public func read(_ url: URL) throws -> FileContents {
        try via(url) { try $0.read($1) }
    }

    public func write(_ text: String, encoding: UInt, to url: URL) throws -> Date? {
        try via(url) { try $0.write(text, encoding: encoding, to: $1) }
    }

    public func write(_ text: String, encoding: UInt, to url: URL, ifStill base: String?) throws -> WriteOutcome {
        try via(url) { try $0.write(text, encoding: encoding, to: $1, ifStill: base) }
    }

    public func search(_ query: String, in urls: [URL], limit: Int) -> [SearchHit] {
        dispatchPrecondition(condition: .notOnQueue(.main))
        var out: [SearchHit] = []
        // Grouped so a remote machine is asked once for all of its files.
        for (_, group) in Dictionary(grouping: urls, by: transportKey(for:)) where out.count < limit {
            let routed = group.map { ($0, route($0.path)) }
            guard let first = routed.first else { continue }
            var named = Dictionary(routed.map { ($0.1.path, $0.0) }, uniquingKeysWith: { a, _ in a })
            var hits: [(path: String, line: Int, text: String)]
            do {
                hits = try first.1.transport.search(query, in: routed.map { $0.1.path }, limit: limit - out.count)
            } catch {
                if let host = first.1.host { markUnreachable(host, "\(error)") }
                named = Dictionary(group.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
                hits = (try? local.search(query, in: group.map(\.path), limit: limit - out.count)) ?? []
            }
            out += hits.compactMap { hit in named[hit.path].map { SearchHit(url: $0, line: hit.line, text: hit.text) } }
        }
        return out
    }

    public func stamps(of urls: [URL]) -> [URL: FileStamp] {
        dispatchPrecondition(condition: .notOnQueue(.main))
        var out: [URL: FileStamp] = [:]
        // Grouped so a remote machine is asked once for all of its files.
        for (_, group) in Dictionary(grouping: urls, by: transportKey(for:)) {
            let routed = group.map { ($0, route($0.path)) }
            guard let first = routed.first else { continue }
            let answers: [String: FileStamp]
            let keyed: [(URL, String)]
            do {
                answers = try first.1.transport.stamps(of: routed.map { $0.1.path })
                keyed = routed.map { ($0.0, $0.1.path) }
            } catch {
                if let host = first.1.host { markUnreachable(host, "\(error)") }
                answers = (try? local.stamps(of: group.map(\.path))) ?? [:]
                keyed = group.map { ($0, $0.path) }
            }
            for (url, path) in keyed { if let stamp = answers[path] { out[url] = stamp } }
        }
        return out
    }

    public func exists(_ url: URL) -> Bool {
        (try? via(url) { try $0.exists($1) }) ?? false
    }

    public func contents(of url: URL) -> [URL] {
        let route = route(url.path)
        guard let children = try? via(url, { try $0.contents(of: $1) }) else { return [] }
        // Remote answers are in the remote machine's paths; hand back this Mac's.
        guard route.host != nil, children.first?.hasPrefix(route.path) == true else {
            return children.map { URL.file($0) }
        }
        return children.map { URL.file(url.path + $0.dropFirst(route.path.count)) }
    }

    public func createDirectory(at url: URL) throws {
        try via(url) { try $0.createDirectory(at: $1) }
    }

    public func move(_ url: URL, to destination: URL) throws {
        let target = route(destination.path)
        try via(url) { transport, path in
            // Both ends resolve the same way: a rename stays inside one folder.
            try transport.move(path, to: transport is LocalTransport ? destination.path : target.path)
        }
    }

    public func hasTrash(for url: URL) -> Bool {
        guard route(url.path).host == nil else { return false }
        return (try? FileManager.default.url(for: .trashDirectory, in: .allDomainsMask,
                                             appropriateFor: url, create: false)) != nil
    }

    public func delete(_ url: URL) throws {
        try via(url) { try $0.delete($1) }
    }

    /// Files on a remote machine whose path contains `query`, as this Mac's paths.
    ///
    /// Answered from a list of that machine's Markdown files kept in memory. Listing a
    /// machine takes about 1.5 s when it is idle and 3–4 s when it is busy (measured with a
    /// load average of 20), and every search should not pay that. The list is fetched the
    /// first time a search needs it — never at launch, where it slowed the user's first
    /// opens — refreshed in the background when it is older than two minutes, and fetched
    /// again at once when it has no answer, so a file made a moment ago is still found.
    public func find(_ query: String, in location: Location, limit: Int = 30) -> [URL] {
        dispatchPrecondition(condition: .notOnQueue(.main))
        guard let host = location.sshHost, location.remoteRoot != nil else { return [] }
        let wanted = query.lowercased()
        func search(_ paths: [String]) -> [URL] {
            Array(paths.lazy.filter { $0.lowercased().contains(wanted) }.prefix(limit))
                .compactMap { location.localPath(forRemote: $0) }.map { URL.file($0) }
        }

        lock.lock()
        var cached = remoteIndex[host]
        lock.unlock()
        if cached == nil, let kept = loadKeptIndex(of: host) {
            // The list from last time: enough to answer at once. It is treated as old, so
            // a fresh one is fetched behind this answer.
            cached = (kept, .distantPast)
            lock.lock()
            if remoteIndex[host] == nil { remoteIndex[host] = cached }
            lock.unlock()
        }

        if let cached {
            let hits = search(cached.paths)
            let age = Date().timeIntervalSince(cached.fetched)
            if !hits.isEmpty {
                if age > Self.indexLifetime { refreshIndexInBackground(of: location) }
                return hits
            }
            if age < 5 { return [] }             // just fetched: it really is not there
        }
        return search(fetchIndex(of: location))
    }

    private static let indexLifetime: TimeInterval = 120

    /// One listing of a machine at a time. A search that arrives while one is under way
    /// waits for it and uses its answer, rather than asking the machine the same thing twice.
    private let indexing = NSLock()

    @discardableResult
    private func fetchIndex(of location: Location, inBackground: Bool = false) -> [String] {
        let asked = Date()
        indexing.lock(); defer { indexing.unlock() }
        if let host = location.sshHost {
            lock.lock()
            let fresh = remoteIndex[host].flatMap { $0.fetched >= asked ? $0.paths : nil }
            lock.unlock()
            if let fresh { return fresh }         // fetched while this call waited
        }
        let started = Date()
        // A whole machine is searched from the user's home folder there, not from `/`.
        guard let host = location.sshHost,
              let root = location.isWholeMachine ? location.home : location.remoteRoot,
              let ssh = route(location.localRoot).transport as? SSHTransport, ssh.host == host,
              let paths = try? ssh.index(under: root, extensions: FileTypes.markdown, inBackground: inBackground)
        else { return [] }
        EventLog.emit("remote.index", ["host": host, "files": paths.count,
                                       "ms": Int(Date().timeIntervalSince(started) * 1000)])
        lock.lock()
        remoteIndex[host] = (paths, Date())
        refreshing.remove(host)
        lock.unlock()
        keepIndex(paths, of: host)
        return paths
    }

    // The list is kept on disk between launches, so the first search after starting the
    // app does not have to wait for the machine (2.8–4.5 s when it is busy).

    private func keptIndexURL(of host: String) -> URL {
        let safe = host.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." ? $0 : "_" }
        return controlDirectory.appendingPathComponent("files-" + String(safe) + ".txt")
    }

    private func keepIndex(_ paths: [String], of host: String) {
        try? paths.joined(separator: "\n").write(to: keptIndexURL(of: host), atomically: true, encoding: .utf8)
    }

    private func loadKeptIndex(of host: String) -> [String]? {
        guard let text = try? String(contentsOf: keptIndexURL(of: host), encoding: .utf8), !text.isEmpty else { return nil }
        return text.split(separator: "\n").map(String.init)
    }

    private func refreshIndexInBackground(of location: Location) {
        guard let host = location.sshHost else { return }
        lock.lock()
        let already = !refreshing.insert(host).inserted
        lock.unlock()
        guard !already else { return }
        work.async { self.fetchIndex(of: location, inBackground: true) }
    }

    /// Whether this Mac can run commands on `host` over ssh without being asked anything,
    /// and if so as which ssh host and with which home folder.
    ///
    /// `host` is tried as written, and so are the other names `~/.ssh/config` gives the
    /// same machine — one of them is often tied to a login shell and cannot run commands.
    public func sshAccess(to target: SSHTarget) -> (sshHost: String, home: String)? {
        dispatchPrecondition(condition: .notOnQueue(.main))
        let host = target.destination
        let known = LocationSeeder.sshHosts()
        let address = known.first { $0.names.contains(host) }?.hostName
        let siblings = known.filter { address != nil && $0.hostName == address && !$0.hasRemoteCommand }.flatMap(\.names)
        var tried = Set<String>()
        for candidate in siblings + [host] where tried.insert(candidate).inserted {
            // A one-off transport: nothing is remembered about a machine until it answers.
            let probe = SSHTransport(host: candidate, options: target.options, controlDirectory: controlDirectory)
            if let home = try? probe.home(), !home.isEmpty { return (candidate, home) }
        }
        return nil
    }

    /// A transport to `host`, for asking the machine about itself.
    func transport(to host: String) -> SSHTransport {
        lock.lock(); defer { lock.unlock() }
        let transport = remotes[host] ?? SSHTransport(host: host, controlDirectory: controlDirectory)
        remotes[host] = transport
        return transport
    }

    public func run<T>(deadline: TimeInterval,
                       _ work: @escaping () throws -> T,
                       completion: @escaping (Result<T, Error>) -> Void) {
        lock.lock()
        let tooMany = stuck >= Self.maxStuck
        lock.unlock()
        guard !tooMany else {
            DispatchQueue.main.async { completion(.failure(FileSystemError.busy)) }
            return
        }

        // Whichever of "the work finished" and "the deadline passed" comes first answers.
        var answered = false          // main thread only
        var late = false              // guarded by `lock`

        self.work.async {
            let result = Result { try work() }
            self.lock.lock()
            if late { self.stuck -= 1 }
            self.lock.unlock()
            DispatchQueue.main.async {
                guard !answered else { return }
                answered = true
                completion(result)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + deadline) {
            guard !answered else { return }
            answered = true
            self.lock.lock()
            late = true
            self.stuck += 1
            self.lock.unlock()
            EventLog.emit("files.timeout", ["deadline": deadline])
            completion(.failure(FileSystemError.timedOut))
        }
    }
}

/// Well-known places, so nothing above this module asks the system for them.
public enum Paths {
    public static var home: URL { URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true) }

    public static var applicationSupport: URL {
        home.appendingPathComponent("Library/Application Support/MDWatch", isDirectory: true)
    }

    /// Where ssh keeps its shared-connection sockets. No spaces (ssh splits an option on
    /// them) and short (a socket path is limited to about a hundred characters).
    public static var controlSockets: URL {
        home.appendingPathComponent("Library/Caches/MDWatch", isDirectory: true)
    }

    /// Mounted volumes — candidate homes for a path written on another machine.
    public static func mountedVolumes() -> [URL] {
        (try? FileManager.default.contentsOfDirectory(
            at: URL(fileURLWithPath: "/Volumes", isDirectory: true), includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles])) ?? []
    }
}
