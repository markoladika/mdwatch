import Foundation

// Finding words inside files.

/// One line of one file that contains what was searched for.
public struct SearchHit: Equatable {
    public let url: URL
    /// 1-based.
    public let line: Int
    public let text: String
    public init(url: URL, line: Int, text: String) {
        self.url = url; self.line = line; self.text = text
    }
}

public enum ContentSearch {

    /// Shorter than this finds half of every file.
    public static let shortestQuery = 3
    public static let perFile = 3
    static let longestShown = 160

    /// The lines of `text` that contain `query`, whatever the case; at most `limit`.
    public static func lines(matching query: String, in text: String, limit: Int = perFile) -> [(line: Int, text: String)] {
        let wanted = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard wanted.count >= shortestQuery else { return [] }
        var out: [(Int, String)] = []
        var number = 0
        text.enumerateLines { line, stop in
            number += 1
            guard line.lowercased().contains(wanted) else { return }
            out.append((number, shown(line, around: wanted)))
            if out.count >= limit { stop = true }
        }
        return out
    }

    /// The line, trimmed; a long one is cut so the match stays in view.
    public static func shown(_ line: String, around wanted: String) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.count > longestShown else { return trimmed }
        let lowered = trimmed.lowercased()
        let at = lowered.range(of: wanted).map { lowered.distance(from: lowered.startIndex, to: $0.lowerBound) } ?? 0
        let from = max(0, min(at - 40, trimmed.count - longestShown))
        let start = trimmed.index(trimmed.startIndex, offsetBy: from)
        let end = trimmed.index(start, offsetBy: min(longestShown, trimmed.count - from))
        return (from > 0 ? "…" : "") + trimmed[start..<end] + (end < trimmed.endIndex ? "…" : "")
    }
}
