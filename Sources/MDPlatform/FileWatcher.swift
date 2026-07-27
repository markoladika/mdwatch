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
