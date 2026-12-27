import Foundation

// A location is another machine's folder as this Mac sees it.
//
//   on s20:            /home/marko/dev/hub/APP.md      (remoteRoot + rest)
//   on this Mac:       /Volumes/dev/hub/APP.md         (localRoot + rest)
//
// A machine can also be reached with no folder of it mounted here at all. Then it has a
// made-up place on this Mac, `/ssh/<host>`, standing for the machine's whole file tree:
//
//   on the machine:    /srv/notes/a.md
//   on this Mac:       /ssh/<host>/srv/notes/a.md      (read and written over ssh)
//
// It is data, not code: stored in preferences, edited in Settings. Everything that needs
// to translate a path, mount a share or reach the machine reads it from here.

public struct Location: Codable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    /// Where the folder appears on this Mac, e.g. `/Volumes/dev`.
    public var localRoot: String
    /// The same folder as the other machine names it, e.g. `/home/marko/dev`.
    public var remoteRoot: String?
    /// What mounts it, e.g. `smb://marko@host/dev`.
    public var mountURL: String?
    /// An ssh host that runs commands without a prompt, e.g. `s20-raw`.
    public var sshHost: String?
    /// Other names the machine goes by in a pasted path: `s20:/home/…`.
    public var aliases: [String]
    /// What else ssh needs to reach it: `-p 2222`, `-i ~/.ssh/key`. Never a password.
    public var sshOptions: [String]?
    /// The user's home folder on that machine — what `~` means there. Asked once.
    public var home: String?

    public init(id: UUID = UUID(), name: String, localRoot: String, remoteRoot: String? = nil,
                mountURL: String? = nil, sshHost: String? = nil, aliases: [String] = [], home: String? = nil) {
        self.id = id
        self.name = name
        self.localRoot = Self.trimmed(localRoot)
        self.remoteRoot = remoteRoot.map(Self.trimmed)
        self.mountURL = mountURL
        self.sshHost = sshHost
        self.aliases = aliases
        self.home = home
    }

    /// Where machines with nothing mounted appear on this Mac.
    public static let sshPrefix = "/ssh/"

    /// A machine reached over ssh alone: all of it, under `/ssh/<host>`.
    public static func machine(named name: String, sshHost: String, options: [String] = [], home: String?) -> Location {
        var location = Location(name: name, localRoot: sshPrefix + sshHost, remoteRoot: "/", sshHost: sshHost,
                                aliases: name == sshHost ? [] : [name], home: home)
        location.sshOptions = options.isEmpty ? nil : options
        return location
    }

    /// True when the location is a whole machine rather than one folder of it.
    public var isWholeMachine: Bool { remoteRoot == "/" }

    public func holds(local path: String) -> Bool { Self.isUnder(path, localRoot) }

    /// `/Volumes/dev/a.md` -> `/home/marko/dev/a.md`
    public func remotePath(forLocal path: String) -> String? {
        guard let remoteRoot, holds(local: path) else { return nil }
        let rest = path.dropFirst(localRoot.count)
        if remoteRoot == "/" { return rest.isEmpty ? "/" : String(rest) }
        return remoteRoot + rest
    }

    /// `/home/marko/dev/a.md` -> `/Volumes/dev/a.md`
    public func localPath(forRemote path: String) -> String? {
        guard let remoteRoot, Self.isUnder(path, remoteRoot) else { return nil }
        if remoteRoot == "/" { return path == "/" ? localRoot : localRoot + path }
        return localRoot + path.dropFirst(remoteRoot.count)
    }

    /// True when `host` names this machine.
    public func answers(to host: String) -> Bool {
        // `marko@server` and `server` are the same machine.
        let bare = { (s: String) in (s.split(separator: "@").last.map(String.init) ?? s).lowercased() }
        let h = bare(host)
        return ([name, sshHost].compactMap { $0 } + aliases).contains { bare($0) == h }
    }

    static func isUnder(_ path: String, _ root: String) -> Bool {
        root == "/" ? path.hasPrefix("/") : (path == root || path.hasPrefix(root + "/"))
    }

    private static func trimmed(_ path: String) -> String {
        var p = path.trimmingCharacters(in: .whitespaces)
        while p.count > 1, p.hasSuffix("/") { p.removeLast() }
        return p
    }
}

public final class LocationStore {

    private let prefs: PreferencesPort
    private let key = "locations"
    public private(set) var all: [Location] = []
    public var onChange: (() -> Void)?

    public init(preferences: PreferencesPort) {
        self.prefs = preferences
        if let json = prefs.string(forKey: key), let data = json.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([Location].self, from: data) {
            all = decoded
        }
    }

    public func replaceAll(_ locations: [Location]) {
        all = locations
        guard let data = try? JSONEncoder().encode(locations),
              let json = String(data: data, encoding: .utf8) else { return }
        prefs.setString(json, forKey: key)
        onChange?()
    }

    public func location(holding path: String) -> Location? {
        // Longest root wins, so a location inside another is still found.
        all.filter { $0.holds(local: path) }.max { $0.localRoot.count < $1.localRoot.count }
    }
}
