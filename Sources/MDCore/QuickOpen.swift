import Foundation

// REQ-119 — find a tracked file from a few typed letters.
//
// One of the strategies behind the single open field. What a pasted path means and where
// its file is are PathInput's and PathResolver's jobs (Open/).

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
