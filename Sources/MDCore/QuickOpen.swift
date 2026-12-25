import Foundation

// REQ-119 — one input that either opens a path or finds a tracked file.
//
// Two jobs behind one field, because the user does not want to choose a mode first:
// paste an absolute path and it opens that file; type a few letters and it searches
// what MDWatch already tracks.

public enum QuickOpen {

    public struct Match: Equatable {
        public let url: URL
        public let container: String
        /// Higher is better. Only meaningful within one result set.
        public let score: Int
        public init(url: URL, container: String, score: Int) {
            self.url = url; self.container = container; self.score = score
        }
    }

    /// A query that names a filesystem location rather than describing one.
    ///
    /// `~` is expanded against the supplied home — `MDCore` may not ask the system where
    /// home is (REQ-704). Quotes and stray whitespace are stripped because a path pasted
    /// from a terminal usually arrives wearing them.
    public static func path(from query: String, home: URL) -> URL? {
        var q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.count >= 2, (q.hasPrefix("\"") && q.hasSuffix("\"")) || (q.hasPrefix("'") && q.hasSuffix("'")) {
            q = String(q.dropFirst().dropLast())
        }
        q = q.replacingOccurrences(of: "\\ ", with: " ")   // shell-escaped spaces
        guard !q.isEmpty else { return nil }

        if q == "~" { return home }
        if q.hasPrefix("~/") {
            return home.appendingPathComponent(String(q.dropFirst(2))).standardizedFileURL
        }
        guard q.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: q).standardizedFileURL
    }

    /// Finds a file whose path was written on another machine.
    ///
    /// The same file has different names depending on who is looking:
    ///
    ///     /home/marko/dev/producting.ai/x.md    an agent on the server
    ///     /Volumes/dev/producting.ai/x.md       this Mac, through the mount
    ///
    /// Rather than ask the user to configure a mapping, walk the path from the left and
    /// try each remaining suffix under every mounted volume. The first that exists wins.
    /// `/home/marko/dev/producting.ai/x.md` under `/Volumes/dev` finds it at the fourth
    /// try, and a wrong guess is impossible — the file has to actually be there.
    ///
    /// - Parameters:
    ///   - volumes: candidate roots, e.g. the contents of `/Volumes`.
    ///   - exists: supplied by the caller; `MDCore` does not touch the filesystem.
    public static func locate(_ foreign: URL,
                              volumes: [URL],
                              exists: (URL) -> Bool) -> URL? {
        if exists(foreign) { return foreign }

        // Path components without the leading "/". Longest suffix first, so the most
        // specific match wins and a short tail like "x.md" is the last resort.
        let parts = foreign.pathComponents.filter { $0 != "/" }
        guard !parts.isEmpty else { return nil }

        for volume in volumes {
            for start in 0..<parts.count {
                let candidate = parts[start...].reduce(volume) { $0.appendingPathComponent($1) }
                if exists(candidate) { return candidate }
            }
        }
        return nil
    }

    /// Ranks tracked files against a typed fragment.
    ///
    /// Subsequence matching, not substring: `l0pa` finds `L0_product_architect…`, which
    /// is the point of a quick-open. Ties break toward the file name over the folder,
    /// then toward shorter names, so an exact file beats a long path that happens to
    /// contain the letters.
    public static func search(_ query: String,
                              in containers: [Container],
                              limit: Int = 20) -> [Match] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }

        var out: [Match] = []
        for container in containers {
            for url in container.urls {
                let name = url.lastPathComponent.lowercased()
                let full = url.path.lowercased()

                var score: Int
                if name == q                       { score = 1000 }
                else if name.hasPrefix(q)          { score = 900 }
                else if name.contains(q)           { score = 800 }
                else if isSubsequence(q, of: name) { score = 700 }
                else if full.contains(q)           { score = 400 }
                else if isSubsequence(q, of: full) { score = 200 }
                else { continue }

                // Shorter names rank higher at equal quality.
                score -= min(name.count, 99)
                out.append(Match(url: url, container: container.name, score: score))
            }
        }
        return out.sorted {
            $0.score != $1.score ? $0.score > $1.score
                                 : $0.url.lastPathComponent < $1.url.lastPathComponent
        }.prefix(limit).map { $0 }
    }

    /// Every character of `needle`, in order, somewhere in `haystack`.
    static func isSubsequence(_ needle: String, of haystack: String) -> Bool {
        var i = needle.startIndex
        guard i != needle.endIndex else { return true }
        for ch in haystack where ch == needle[i] {
            i = needle.index(after: i)
            if i == needle.endIndex { return true }
        }
        return false
    }
}
