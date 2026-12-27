import Foundation
import MDCore

// REQ-201, REQ-1512, REQ-1730 — the one thing that watches files. It has no timer.
//
// It is TOLD when something changed, and only then looks:
//
//   files on this Mac          the system's file-event stream (LocalWatcher)
//   files on another machine   that machine's own change notices, over one ssh
//                              connection held while the app is open (RemoteWatcher)
//   anything else              looked at when asked: `refresh()`, which the app calls when
//                              it comes to the front
//
// "Looking" is one pass over the files reached the same way, off the main thread. A way
// that hangs holds up only its own files.

public final class LibraryMonitor {

    /// Called on the main thread: files whose contents changed (or came back), and every
    /// tracked path that is not there right now.
    public var onUpdate: ((_ changed: [URL], _ missing: Set<String>) -> Void)?

    private let fs: FileSystemAdapter
    private let state = DispatchQueue(label: "app.mdwatch.monitor")
    private var watched: [URL] = []
    /// `.some(nil)` = seen missing; absent = not looked at yet.
    private var known: [String: FileStamp?] = [:]
    private var busy: Set<String> = []
    private var again: Set<String> = []
    private var queues: [String: DispatchQueue] = [:]
    private var publishedMissing: Set<String> = []
    private var reported: Set<String> = []

    private lazy var local = LocalWatcher { [weak self] in self?.changed(in: nil) }
    private var remotes: [String: RemoteWatcher] = [:]

    public init(fileSystem: FileSystemAdapter) {
        self.fs = fileSystem
    }

    /// Replaces the set of watched files. Returns at once.
    public func watch(_ urls: [URL]) {
        state.async {
            let wanted = Set(urls.map(\.path))
            self.watched = Array(Set(urls))
            self.known = self.known.filter { wanted.contains($0.key) }
            self.arm()
            self.look(at: nil)
        }
    }

    /// Looks at everything once. For what nothing reports on: a mounted drive whose
    /// server does not send notices, a machine whose watcher could not start.
    public func refresh() {
        state.async { self.arm(); self.look(at: nil) }
    }

    public func stop() {
        state.async {
            self.watched = []
            self.local.watch([])
            self.remotes.values.forEach { $0.stop() }
            self.remotes = [:]
        }
    }

    /// How it is watching — the measurement behind "no polling".
    public func diagnostics(_ completion: @escaping (_ timers: Int, _ groups: [String], _ push: [String]) -> Void) {
        state.async {
            let groups = Array(Set(self.watched.map(self.fs.transportKey(for:)))).sorted()
            let push = (self.local.isWatching ? ["local"] : []) + self.remotes.filter { $0.value.isPushing }.keys.sorted()
            DispatchQueue.main.async { completion(0, groups, push) }
        }
    }

    // MARK: - On the state queue

    /// Points each watcher at the folders its files are in.
    private func arm() {
        let groups = Dictionary(grouping: watched, by: fs.transportKey(for:))
        // Everything reachable as a local path gets file events — also a mounted drive,
        // where they cover changes made from this Mac.
        local.watch(groups.filter { !$0.key.hasPrefix("ssh:") }.values.flatMap { $0 })

        for (key, urls) in groups where key.hasPrefix("ssh:") {
            let paths = urls.compactMap { fs.remotePath(for: $0) }
            let watcher = remotes[key] ?? RemoteWatcher(host: String(key.dropFirst(4)),
                                                         options: fs.sshOptions(for: String(key.dropFirst(4))),
                                                         controlDirectory: fs.controlDirectory) { [weak self] in
                self?.changed(in: key)
            }
            remotes[key] = watcher
            watcher.watch(paths)
        }
        for key in remotes.keys where groups[key] == nil {
            remotes.removeValue(forKey: key)?.stop()
        }
    }

    /// A watcher reports a change. `group` nil = somewhere on this Mac.
    private func changed(in group: String?) {
        state.async { self.look(at: group.map { [$0] } ?? self.localGroups) }
    }

    private var localGroups: [String] {
        Array(Set(watched.map(fs.transportKey(for:)))).filter { !$0.hasPrefix("ssh:") }
    }

    /// One pass over the named groups (nil = all). A group already being looked at is
    /// looked at once more when that pass ends, so a change during a pass is not missed.
    private func look(at only: [String]?) {
        let groups = Dictionary(grouping: watched, by: fs.transportKey(for:))
        for (key, urls) in groups where only == nil || only!.contains(key) {
            guard !busy.contains(key) else { again.insert(key); continue }
            busy.insert(key)
            let queue = queues[key] ?? DispatchQueue(label: "app.mdwatch.monitor." + key, qos: .utility)
            queues[key] = queue
            let started = Date()
            queue.async { [fs] in
                let stamps = fs.stamps(of: urls)
                self.state.async { self.apply(stamps, for: urls, group: key, started: started) }
            }
        }
    }

    private func apply(_ stamps: [URL: FileStamp], for urls: [URL], group: String, started: Date) {
        busy.remove(group)
        let wanted = Set(watched.map(\.path))
        var changed: [URL] = []

        for url in urls where wanted.contains(url.path) {
            let now = stamps[url]
            if let before = known[url.path] {
                // Reported when it changed or came back — never when it merely vanished,
                // which is not new contents to read.
                if before != now, now != nil { changed.append(url) }
            }
            known[url.path] = .some(now)
        }

        let ms = Int(Date().timeIntervalSince(started) * 1000)
        if reported.insert(group).inserted || ms > 1000 {
            EventLog.emit("monitor.pass", ["group": group, "files": urls.count, "ms": ms])
        }
        if again.remove(group) != nil { look(at: [group]) }

        let missing = Set(known.filter { $0.value == nil }.keys)
        guard !changed.isEmpty || missing != publishedMissing else { return }
        publishedMissing = missing
        DispatchQueue.main.async { self.onUpdate?(changed, missing) }
    }
}
