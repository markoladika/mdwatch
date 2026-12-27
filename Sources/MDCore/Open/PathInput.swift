import Foundation

// Whatever was pasted, turned into "which file, on which machine, at which line".
//
// A path arrives wearing something: quotes from a shell, backticks from chat, a Markdown
// link, a URL scheme, a `host:` prefix, a `:42` from a compiler message. This strips all
// of that and keeps what it said. It decides nothing about where the file IS — that is
// PathResolver's job. Pure text; never looks at the disk.

public struct PathQuery: Equatable {
    /// `/abs/path.md`, `~/path.md`, `some/fragment.md` or `name.md` — as written, unwrapped.
    public var path: String
    /// The machine named in the text (`s20:/home/…`, `file://s20/…`), if any.
    public var host: String?
    /// 1-based line to show, from `:42` or `#L42`.
    public var line: Int?

    public init(path: String, host: String? = nil, line: Int? = nil) {
        self.path = path; self.host = host; self.line = line
    }

    public var isAbsolute: Bool { path.hasPrefix("/") }
    public var isHome: Bool { path == "~" || path.hasPrefix("~/") }
    /// The path split into its parts, without `/`, `~` or empty parts.
    public var components: [String] {
        path.split(separator: "/").map(String.init).filter { $0 != "~" && $0 != "." }
    }
}

public enum PathInput {

    public static func parse(_ text: String) -> PathQuery? {
        // One path per paste: the first line that has anything on it.
        guard var s = text.split(whereSeparator: \.isNewline)
                .map({ $0.trimmingCharacters(in: .whitespaces) })
                .first(where: { !$0.isEmpty }) else { return nil }
        var query = PathQuery(path: "")

        s = unwrapped(s)
        if let target = markdownLinkTarget(s) { s = unwrapped(target) }

        if let url = URLComponents(string: s), let scheme = url.scheme?.lowercased() {
            switch scheme {
            case "mdwatch":
                let items = url.queryItems ?? []
                guard let path = items.first(where: { $0.name == "path" })?.value, !path.isEmpty else { return nil }
                query.host = items.first { $0.name == "host" }?.value
                query.line = items.first { $0.name == "line" }?.value.flatMap(Int.init)
                s = path
            case "file":
                if let host = url.host, !host.isEmpty, host != "localhost" { query.host = host }
                s = url.path
                query.line = lineFromFragment(url.fragment)
            case "ssh", "sftp":
                query.host = url.host
                s = url.path
                query.line = lineFromFragment(url.fragment)
            case "http", "https":
                // A repository page: https://host/group/repo/-/blob/main/docs/A.md#L10
                // The file is `repo/docs/A.md` somewhere on a disk.
                guard let fragment = repositoryPath(url.path) else { return nil }
                query.line = lineFromFragment(url.fragment)
                s = fragment
            default:
                break            // `s20:/path` parses as a scheme too; handled below
            }
        }

        // `#L42` on a plain path.
        if let hash = s.range(of: "#", options: .backwards),
           let line = lineFromFragment(String(s[hash.upperBound...])) {
            query.line = line
            s = String(s[..<hash.lowerBound])
        }
        // `:42` or `:42:7` on the end.
        if let match = s.range(of: #":(\d+)(:\d+)?$"#, options: .regularExpression) {
            let digits = s[match].dropFirst().prefix { $0.isNumber }
            query.line = query.line ?? Int(digits)
            s = String(s[..<match.lowerBound])
        }
        s = unwrapped(s)          // quotes that sat inside the line suffix: "a b.md":42
        // `host:/abs` or `host:~/x`. A bare `name:rest` is not a host — only a slash or tilde says so.
        if query.host == nil,
           let match = s.range(of: #"^([A-Za-z0-9._-]+@)?[A-Za-z0-9][A-Za-z0-9._-]*:(?=[/~])"#, options: .regularExpression) {
            query.host = String(s[match].dropLast())
            s = String(s[match.upperBound...])
        }

        s = s.replacingOccurrences(of: "\\ ", with: " ")          // shell-escaped spaces
        while let last = s.last, ",;".contains(last) { s.removeLast() }   // trailing prose punctuation
        s = s.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return nil }
        query.path = s
        return query
    }

    // MARK: - Pieces

    /// Removes matching quotes, backticks, angle brackets and parentheses from both ends.
    private static func unwrapped(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespaces)
        let pairs: [(Character, Character)] = [("\"", "\""), ("'", "'"), ("`", "`"), ("<", ">"), ("(", ")"),
                                               ("\u{201C}", "\u{201D}"), ("\u{2018}", "\u{2019}")]
        var changed = true
        while changed, s.count >= 2 {
            changed = false
            for (open, close) in pairs where s.first == open && s.last == close {
                s = String(s.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                changed = true
            }
        }
        return s
    }

    /// `[label](target)` or `[label](target "title")` -> target.
    private static func markdownLinkTarget(_ text: String) -> String? {
        guard let match = text.range(of: #"\]\(([^)\s]+)(\s+"[^"]*")?\)"#, options: .regularExpression) else { return nil }
        let inner = text[match].dropFirst(2).dropLast()
        return String(inner.split(separator: " ", maxSplits: 1)[0])
    }

    private static func lineFromFragment(_ fragment: String?) -> Int? {
        guard let fragment, let match = fragment.range(of: #"^L?(\d+)"#, options: .regularExpression) else { return nil }
        return Int(fragment[match].drop { !$0.isNumber })
    }

    /// `/group/repo/-/blob/main/docs/A.md` or `/owner/repo/blob/main/docs/A.md` -> `repo/docs/A.md`
    private static func repositoryPath(_ path: String) -> String? {
        let parts = path.split(separator: "/").map(String.init)
        guard let blob = parts.firstIndex(where: { $0 == "blob" || $0 == "raw" || $0 == "tree" }),
              blob >= 1, blob + 2 < parts.count else { return nil }
        let repoIndex = parts[blob - 1] == "-" ? blob - 2 : blob - 1
        guard repoIndex >= 0 else { return nil }
        return ([parts[repoIndex]] + parts[(blob + 2)...]).joined(separator: "/")
    }
}
