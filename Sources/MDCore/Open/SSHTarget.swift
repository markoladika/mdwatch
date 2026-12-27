import Foundation

// Whatever the user pastes about how they connect, turned into what ssh needs.
//
//   ssh marko@100.64.0.20                    marko@server:/srv/notes/a.md
//   ssh -p 2222 -i ~/.ssh/key marko@server    ssh://marko@server:2222
//   server                                     scp marko@server:/a/b.md .
//
// Pure text. Only a destination and the few options that say WHERE and AS WHOM are kept;
// everything else in the pasted line is dropped. Nothing here is ever run by a shell: the
// parts become separate arguments to ssh.

public struct SSHTarget: Equatable {
    /// `user@host` or `host` — what ssh is told to connect to.
    public let destination: String
    /// `-p 2222`, `-i ~/.ssh/key`, `-J jump` — as separate arguments.
    public let options: [String]
    /// A file path that came with it (`user@host:/path`), if any.
    public let path: String?

    public init(destination: String, options: [String] = [], path: String? = nil) {
        self.destination = destination; self.options = options; self.path = path
    }

    /// The machine's name without the user: what it is called in the app.
    public var name: String { destination.split(separator: "@").last.map(String.init) ?? destination }

    /// Options that take a value and are safe to keep.
    private static let kept: Set<String> = ["-p", "-i", "-J", "-l"]
    /// Options that take a value and are dropped with it.
    private static let droppedWithValue: Set<String> = ["-o", "-F", "-L", "-R", "-D", "-W", "-b", "-c", "-e", "-m", "-S", "-w", "-E", "-B", "-I", "-Q", "-O"]
    private static let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-@%[]:")

    public static func parse(_ text: String) -> SSHTarget? {
        guard let line = text.split(whereSeparator: \.isNewline)
                .map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty }) else { return nil }
        var words = line.split(separator: " ").map(String.init)
        if let first = words.first, ["ssh", "scp", "sftp", "mosh", "$"].contains(first) { words.removeFirst() }
        if words.first == "ssh" { words.removeFirst() }          // "$ ssh …"

        var options: [String] = []
        var destination: String?
        var index = 0
        while index < words.count {
            let word = words[index]
            if word.hasPrefix("-") {
                let flag = String(word.prefix(2)), attached = String(word.dropFirst(2))
                let takesValue = kept.contains(flag) || droppedWithValue.contains(flag)
                let value = !attached.isEmpty ? attached : (takesValue && index + 1 < words.count ? words[index + 1] : "")
                if takesValue && attached.isEmpty { index += 1 }
                if kept.contains(flag), !value.isEmpty, !value.hasPrefix("-") { options += [flag, value] }
            } else if destination == nil {
                destination = word
            }
            index += 1
        }
        guard var target = destination else { return nil }

        var path: String?
        if let url = URLComponents(string: target), let scheme = url.scheme, ["ssh", "sftp"].contains(scheme), let host = url.host {
            target = (url.user.map { $0 + "@" } ?? "") + host
            if let port = url.port { options += ["-p", String(port)] }
            if url.path.count > 1 { path = url.path }
        } else if let colon = target.firstIndex(of: ":"), !target.hasPrefix("[") {
            let rest = String(target[target.index(after: colon)...])
            target = String(target[..<colon])
            if Int(rest) != nil { options += ["-p", rest] }        // host:2222
            else if !rest.isEmpty { path = rest }                   // host:/path
        }

        // A destination is a name, never an option and never anything a shell would read.
        guard !target.isEmpty, !target.hasPrefix("-"), !target.hasPrefix("@"), !target.hasSuffix("@"),
              target.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return SSHTarget(destination: target, options: options, path: path)
    }
}
