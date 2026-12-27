import Foundation

// Back and forward through the files that were shown, the way a browser does it.

public struct NavigationHistory: Equatable {

    public private(set) var entries: [URL] = []
    /// Index of the file showing now; -1 before anything was shown.
    public private(set) var position = -1

    public init() {}

    public var canGoBack: Bool { position > 0 }
    public var canGoForward: Bool { position >= 0 && position < entries.count - 1 }

    /// A file was shown by any means other than back/forward. Everything "forward" of
    /// here is dropped.
    public mutating func visit(_ url: URL) {
        if position >= 0, entries[position] == url { return }
        entries = Array(entries.prefix(position + 1)) + [url]
        if entries.count > 100 { entries.removeFirst(entries.count - 100) }
        position = entries.count - 1
    }

    public mutating func back() -> URL? {
        guard canGoBack else { return nil }
        position -= 1
        return entries[position]
    }

    public mutating func forward() -> URL? {
        guard canGoForward else { return nil }
        position += 1
        return entries[position]
    }

    /// A file is gone or was renamed: it is no longer somewhere to go back to.
    public mutating func forget(_ url: URL) {
        guard let current = position >= 0 ? entries[position] : nil else { return }
        entries.removeAll { $0 == url }
        position = entries.lastIndex(of: current) ?? entries.count - 1
    }
}
