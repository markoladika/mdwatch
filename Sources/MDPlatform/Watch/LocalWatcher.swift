import Foundation
import CoreServices

// Files on this Mac: the system tells us when something in their folders changes.
//
// One file-event stream for all the folders — no descriptor per file, nothing to re-arm
// when a save replaces a file, and no timer. It says only THAT something changed; the
// monitor then looks at the files.

final class LocalWatcher {

    private let onChange: () -> Void
    private var stream: FSEventStreamRef?
    private var folders: Set<String> = []
    private let queue = DispatchQueue(label: "app.mdwatch.monitor.events")

    var isWatching: Bool { stream != nil }

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
    }

    deinit { close() }

    /// Watches the folders these files are in. Called again whenever the set changes.
    func watch(_ files: [URL]) {
        let wanted = Set(files.map { $0.deletingLastPathComponent().path })
        guard wanted != folders else { return }
        folders = wanted
        close()
        guard !wanted.isEmpty else { return }

        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<LocalWatcher>.fromOpaque(info).takeUnretainedValue().onChange()
        }
        // 0.3 s: a burst of writes (an editor's save is several events) arrives as one notice.
        // WatchRoot: also told when a folder ABOVE a watched one is renamed or removed.
        let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagWatchRoot
        guard let stream = FSEventStreamCreate(nil, callback, &context, Array(wanted) as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3,
                                               FSEventStreamCreateFlags(flags))
        else { return }
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    private func close() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }
}
