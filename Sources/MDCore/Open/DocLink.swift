import Foundation

// What a link inside a document points at. Pure text; never looks at the disk.

public enum DocLink: Equatable {
    /// A web page or a mail address: for the system to open.
    case web(URL)
    /// A heading in the document that is open.
    case anchor(String)
    /// A Markdown file, as text for the open route. `exact` is the path the link names when
    /// read from the folder of the document it is in; `asWritten` is what the link said,
    /// for the search that follows when nothing is at `exact`.
    case file(exact: String, asWritten: String, anchor: String?)
    /// A file that is not Markdown: for the system to open.
    case other(URL)

    public static func parse(_ href: String, from document: URL?) -> DocLink? {
        let raw = href.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if raw.hasPrefix("#") {
            let name = String(raw.dropFirst())
            return name.isEmpty ? nil : .anchor(name.removingPercentEncoding ?? name)
        }

        if let scheme = scheme(of: raw) {
            switch scheme {
            case "mdwatch", "ssh", "sftp":
                return .file(exact: raw, asWritten: raw, anchor: nil)
            case "file":
                guard let url = URL(string: raw) else { return nil }
                return local(url.path, fragment: url.fragment, asWritten: url.path)
            default:
                return URL(string: raw).map(DocLink.web)
            }
        }

        let parts = raw.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let written = String(parts[0]).removingPercentEncoding ?? String(parts[0])
        guard !written.isEmpty else { return nil }
        var path = written
        if !path.hasPrefix("/"), !path.hasPrefix("~"), let document {
            path = URL.lexicallyNormalized(document.deletingLastPathComponent().path + "/" + path)
        }
        return local(path, fragment: parts.count > 1 ? String(parts[1]) : nil, asWritten: written)
    }

    private static func local(_ path: String, fragment: String?, asWritten: String) -> DocLink {
        let anchor = fragment.flatMap { $0.isEmpty ? nil : ($0.removingPercentEncoding ?? $0) }
        // `notes.md:42` — the line travels with the path; the open route reads it.
        let bare = path.replacingOccurrences(of: #":\d+(-\d+)?$"#, with: "", options: .regularExpression)
        let ext = (bare as NSString).pathExtension.lowercased()
        if ext.isEmpty || FileTypes.markdown.contains(ext) {
            // `#L42` is a line, not a heading; the open route reads that too.
            if let anchor, anchor.range(of: #"^L\d+"#, options: .regularExpression) != nil {
                return .file(exact: path + "#" + anchor, asWritten: asWritten + "#" + anchor, anchor: nil)
            }
            return .file(exact: path, asWritten: asWritten, anchor: anchor)
        }
        return .other(URL.file(bare))
    }

    private static func scheme(of text: String) -> String? {
        guard let match = text.range(of: #"^[A-Za-z][A-Za-z0-9+.-]+:"#, options: .regularExpression) else { return nil }
        let name = text[match].dropLast().lowercased()
        // `C:` is a drive and `notes.md:42` is a line, not a scheme: a scheme is followed
        // by `//`, or is one of the few that are not.
        let rest = text[match.upperBound...]
        return rest.hasPrefix("//") || ["mailto", "tel"].contains(name) ? name : nil
    }

    /// The name a heading gets in a link: `## What changed, and why` -> `what-changed-and-why`.
    public static func slug(_ heading: String) -> String {
        let kept = heading.lowercased().unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0) || $0 == " " || $0 == "-" || $0 == "_"
        }
        return String(String.UnicodeScalarView(kept))
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: " ", with: "-")
    }
}
