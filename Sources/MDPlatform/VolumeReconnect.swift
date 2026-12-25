import Foundation
import MDCore

// REQ-1760 — remember where a network volume came from, and bring it back.
//
// The complaint this answers: in other editors a dropped connection means the files are
// simply gone, and you go to Finder and mount the share again by hand. MDWatch records
// the mount source the first time it sees a remote file, so the path is enough to
// reconnect later. Credentials stay in the Keychain — this never sees a password.

public final class VolumeReconnect {

    private let prefs: PreferencesPort
    private let key = "volumeSources"          // "/Volumes/dev" -> "//marko@host/dev|smbfs"

    public init(preferences: PreferencesPort) { self.prefs = preferences }

    /// Every mount seen so far: `/Volumes/dev` -> `//marko@host/dev|smbfs`.
    public var sources: [String: String] { load() }

    // MARK: - Remembering

    /// Records the mount behind every tracked path that is currently reachable.
    /// Cheap: one `statfs` per distinct volume, not per file.
    public func remember(_ urls: [URL]) {
        var known = load()
        var seen = Set<String>()
        for url in urls {
            guard let root = RemoteVolume.volumeRoot(for: url), !seen.contains(root) else { continue }
            seen.insert(root)
            guard let m = RemoteVolume.mount(of: url), m.isNetwork, m.point == root else { continue }
            known[root] = "\(m.source)|\(m.type)"
        }
        save(known)
    }

    // MARK: - Reconnecting

    public struct Attempt {
        public let volume: String
        public let url: URL
    }

    /// Volumes that tracked files need and that are not mounted right now.
    public func missingVolumes(for urls: [URL]) -> [Attempt] {
        let known = load()
        var out: [String: Attempt] = [:]
        for url in urls {
            guard let root = RemoteVolume.volumeRoot(for: url), out[root] == nil else { continue }
            var isDir: ObjCBool = false
            let mounted = FileManager.default.fileExists(atPath: root, isDirectory: &isDir) && isDir.boolValue
            guard !mounted, let stored = known[root] else { continue }
            let parts = stored.split(separator: "|", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            let m = RemoteVolume.Mount(source: parts[0], point: root, type: parts[1])
            guard let remount = m.remountURL else { continue }
            out[root] = Attempt(volume: root, url: remount)
        }
        return Array(out.values).sorted { $0.volume < $1.volume }
    }

    /// Asks macOS to mount it. Returns when the volume appears or `timeout` elapses.
    ///
    /// `NSWorkspace.open` is deliberate: it goes through the same path as double-clicking
    /// a share, so the Keychain supplies the password and the user is prompted only if
    /// there is genuinely no stored credential.
    @discardableResult
    public func reconnect(_ attempt: Attempt, timeout: TimeInterval = 12, open: (URL) -> Bool) -> Bool {
        guard open(attempt.url) else { return false }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: attempt.volume, isDirectory: &isDir), isDir.boolValue {
                return true
            }
            Thread.sleep(forTimeInterval: 0.4)
        }
        return false
    }

    // MARK: - Storage

    private func load() -> [String: String] {
        guard let raw = prefs.string(forKey: key),
              let data = raw.data(using: .utf8),
              let map = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return map
    }

    private func save(_ map: [String: String]) {
        guard let data = try? JSONEncoder().encode(map),
              let json = String(data: data, encoding: .utf8) else { return }
        prefs.setString(json, forKey: key)
    }
}
