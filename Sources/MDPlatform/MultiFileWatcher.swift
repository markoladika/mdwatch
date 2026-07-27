import Foundation
import MDCore

// REQ-1512 — a watcher per tracked file, sharing FileWatcherAdapter's atomic-save
// re-arm (REQ-202) rather than reimplementing it.

public final class MultiFileWatcherAdapter: MultiWatcherPort {

    private var watchers: [String: FileWatcherAdapter] = [:]

    public init() {}

    public func watchAll(_ urls: [URL], onChange: @escaping (URL) -> Void) {
        let wanted = Set(urls.map(\.path))

        for (path, watcher) in watchers where !wanted.contains(path) {
            watcher.stop()
            watchers.removeValue(forKey: path)
        }

        for url in urls where watchers[url.path] == nil {
            let watcher = FileWatcherAdapter()
            watcher.watch(url) { onChange(url) }
            watchers[url.path] = watcher
        }
    }

    public func stopAll() {
        watchers.values.forEach { $0.stop() }
        watchers.removeAll()
    }

    deinit { stopAll() }
}
