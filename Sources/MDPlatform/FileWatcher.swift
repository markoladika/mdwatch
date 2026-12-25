import Foundation
import MDCore

// REQ-201, REQ-202 — watch one file, and survive atomic saves.
//
// Moved from main.swift:35. Behaviour is unchanged; it now conforms to WatcherPort
// so MDCore never sees DispatchSource.
//
// Why the re-arm exists: an atomic write replaces the file, so the fd we hold points
// at the old inode and goes silent. On delete/rename/revoke we cancel and re-open.

public final class FileWatcherAdapter: WatcherPort {

    private var url: URL?
    private var source: DispatchSourceFileSystemObject?
    private var fd: Int32 = -1
    private var onChange: (() -> Void)?
    private var rearmWork: DispatchWorkItem?

    // REQ-1730 — polling fallback for network volumes. See RemoteVolume for the
    // measurements: a server-side change fires no kernel event at all.
    private var poll: DispatchSourceTimer?
    /// 2s matched the observed SMB attribute-cache expiry. Faster buys nothing; the
    /// answer is cached, and asking more often only spends round trips.
    private let pollInterval: TimeInterval = 2

    /// Delay before re-opening after the inode is replaced. Empirical — see REQ-802,
    /// which should pin this down with a contract test rather than a tuned constant.
    private let rearmDelay: TimeInterval = 0.15

    public init() {}

    public func watch(_ url: URL, onChange: @escaping () -> Void) {
        stop()
        self.url = url
        self.onChange = onChange
        start()
    }

    public func stop() {
        rearmWork?.cancel(); rearmWork = nil
        source?.cancel(); source = nil
        poll?.cancel(); poll = nil
        if fd >= 0 { close(fd); fd = -1 }
    }

    deinit { stop() }

    // MARK: - Internals

    private func start() {
        guard let url else { return }
        fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { scheduleRearm(); return }

        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .attrib, .delete, .rename, .revoke],
            queue: .main)

        src.setEventHandler { [weak self] in
            guard let self, let s = self.source else { return }
            let flags = s.data
            self.onChange?()
            if flags.contains(.delete) || flags.contains(.rename) || flags.contains(.revoke) {
                self.rearm()
            }
        }
        src.setCancelHandler { [weak self] in
            guard let self else { return }
            if self.fd >= 0 { close(self.fd); self.fd = -1 }
        }

        source = src
        src.resume()

        // The kernel source stays armed either way — it is still the fast path for
        // edits made through the mount from this Mac.
        if RemoteVolume.isRemote(url) { startPolling(url) }
    }

    // MARK: - Polling (REQ-1730)

    /// Runs the stat OFF the main thread. A stat on an unreachable network volume
    /// blocks for the mount's timeout, and doing that on the main queue is exactly the
    /// defect REQ-1720 fixed elsewhere — it would freeze the window every 2 seconds.
    private let pollQueue = DispatchQueue(label: "app.mdwatch.watch.poll", qos: .utility)

    private func startPolling(_ url: URL) {
        poll?.cancel()
        let t = DispatchSource.makeTimerSource(queue: pollQueue)
        t.schedule(deadline: .now() + pollInterval, repeating: pollInterval, leeway: .milliseconds(500))

        // Seeded on the poll queue too, so construction never blocks the caller.
        var previous: (Date, UInt64)? = nil
        var seeded = false

        t.setEventHandler { [weak self] in
            guard let self else { return }
            guard let now = Self.stamp(of: url) else { return }   // gone: the kernel path owns that
            if !seeded { previous = now; seeded = true; return }
            guard previous == nil || previous! != now else { return }
            previous = now
            DispatchQueue.main.async { [weak self] in
                // Re-check: the watcher may have been pointed elsewhere, or stopped,
                // while this tick was in flight.
                guard let self, self.url == url else { return }
                self.onChange?()
            }
        }
        poll = t
        t.resume()
    }

    /// Modification date and size together. Either alone misses real edits — a same-second
    /// write keeps the date, and a substitution can keep the size.
    private static func stamp(of url: URL) -> (Date, UInt64)? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: url.path),
              let date = a[.modificationDate] as? Date,
              let size = a[.size] as? UInt64 else { return nil }
        return (date, size)
    }

    private func rearm() {
        source?.cancel(); source = nil
        scheduleRearm()
    }

    private func scheduleRearm() {
        rearmWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.start()
            self.onChange?()
        }
        rearmWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + rearmDelay, execute: work)
    }
}
