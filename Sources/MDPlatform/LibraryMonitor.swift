import Foundation
import MDCore

// REQ-201, REQ-1512, REQ-1730 — the one thing that watches files.
//
// One timer. On each tick the tracked files are checked in groups, one group per way of
// reaching them (the local disk, a volume, a machine over ssh), each group on its own
// queue. A group still busy from the last tick is skipped, so a volume that hangs holds
// up its own files and nothing else. Nothing here runs on the main thread except the
// delivery of results.
//
// It replaces three things that each watched the same files: a kernel source per file
// with a retry loop, a poll timer per remote file, and an existence sweep in the sidebar.

public final class LibraryMonitor {

    /// Called on the main thread: files whose contents changed (or came back), and every
    /// tracked path that is not there right now.
    public var onUpdate: ((_ changed: [URL], _ missing: Set<String>) -> Void)?

    private let fs: FileSystemAdapter
    private let tick: TimeInterval
    /// Remote groups are checked every this many ticks.
    private let remoteEvery: Int

    private let state = DispatchQueue(label: "app.mdwatch.monitor")
    private var timer: DispatchSourceTimer?
    private var watched: [URL] = []
    /// `.some(nil)` = seen missing; absent = not checked yet.
    private var known: [String: FileStamp?] = [:]
    private var busy: Set<String> = []
    private var queues: [String: DispatchQueue] = [:]
    private var ticks = 0
    private var publishedMissing: Set<String> = []
    private var reported: Set<String> = []

    public init(fileSystem: FileSystemAdapter, tick: TimeInterval = 0.5, remoteEvery: Int = 4) {
        self.fs = fileSystem
        self.tick = tick
        self.remoteEvery = remoteEvery
    }

    /// Replaces the set of watched files. Returns at once.
    public func watch(_ urls: [URL]) {
        state.async {
            let wanted = Set(urls.map(\.path))
            self.watched = Array(Set(urls))
            self.known = self.known.filter { wanted.contains($0.key) }
            self.startTimerIfNeeded()
            self.pass(all: true)
        }
    }

    public func stop() {
        state.async { self.timer?.cancel(); self.timer = nil; self.watched = [] }
    }

    /// How many timers and queues exist — the measurement behind "one poller".
    public func diagnostics(_ completion: @escaping (_ timers: Int, _ groups: [String]) -> Void) {
        state.async {
            let groups = Array(self.queues.keys).sorted()
            let timers = self.timer == nil ? 0 : 1
            DispatchQueue.main.async { completion(timers, groups) }
        }
    }

    // MARK: - On the state queue

    private func startTimerIfNeeded() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: state)
        t.schedule(deadline: .now() + tick, repeating: tick, leeway: .milliseconds(50))
        t.setEventHandler { [weak self] in self?.pass(all: false) }
        timer = t
        t.resume()
    }

    private func pass(all: Bool) {
        ticks += 1
        let groups = Dictionary(grouping: watched, by: fs.transportKey(for:))
        for (key, urls) in groups where !busy.contains(key) {
            let isLocal = (key == "local")
            guard all || isLocal || ticks % remoteEvery == 0 else { continue }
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

        let missing = Set(known.filter { $0.value == nil }.keys)
        guard !changed.isEmpty || missing != publishedMissing else { return }
        publishedMissing = missing
        DispatchQueue.main.async { self.onUpdate?(changed, missing) }
    }
}
