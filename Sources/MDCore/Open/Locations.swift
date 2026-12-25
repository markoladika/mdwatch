import Foundation

// A location is another machine's folder as this Mac sees it.
//
//   on s20:            /home/marko/dev/hub/APP.md      (remoteRoot + rest)
//   on this Mac:       /Volumes/dev/hub/APP.md         (localRoot + rest)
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

    public init(id: UUID = UUID(), name: String, localRoot: String, remoteRoot: String? = nil,
                mountURL: String? = nil, sshHost: String? = nil, aliases: [String] = []) {
        self.id = id
        self.name = name
        self.localRoot = Self.trimmed(localRoot)
        self.remoteRoot = remoteRoot.map(Self.trimmed)
        self.mountURL = mountURL
        self.sshHost = sshHost
        self.aliases = aliases
    }

    public func holds(local path: String) -> Bool { Self.isUnder(path, localRoot) }

    /// `/Volumes/dev/a.md` -> `/home/marko/dev/a.md`
    public func remotePath(forLocal path: String) -> String? {
        guard let remoteRoot, holds(local: path) else { return nil }
        return remoteRoot + path.dropFirst(localRoot.count)
    }

    /// `/home/marko/dev/a.md` -> `/Volumes/dev/a.md`
    public func localPath(forRemote path: String) -> String? {
        guard let remoteRoot, Self.isUnder(path, remoteRoot) else { return nil }
        return localRoot + path.dropFirst(remoteRoot.count)
    }

    /// True when `host` names this machine.
    public func answers(to host: String) -> Bool {
        let h = host.lowercased()
        return ([name, sshHost].compactMap { $0 } + aliases).contains { $0.lowercased() == h }
    }

    static func isUnder(_ path: String, _ root: String) -> Bool {
        path == root || path.hasPrefix(root + "/")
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
