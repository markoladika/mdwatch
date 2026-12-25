import Foundation

// The folders on this Mac under which a pasted path fragment is tried.
//
// Derived, not configured: wherever the user already keeps tracked files is where the
// next file probably is. `~/dev/x/a.md` tracked means `~/dev` is a root, so pasting
// `y/b.md` finds `~/dev/y/b.md`.

public enum SearchRoots {

    public static func derive(home: URL, containers: [Container], locations: [Location]) -> [URL] {
        var seen = Set<String>()
        var roots: [URL] = []
        func add(_ path: String) {
            guard seen.insert(path).inserted else { return }
            roots.append(URL(fileURLWithPath: path, isDirectory: true))
        }
        let homePath = home.path
        for path in containers.flatMap(\.paths) where path.hasPrefix(homePath + "/") {
            // The first folder under home that holds a tracked file: ~/dev, ~/Documents, …
            let rest = path.dropFirst(homePath.count + 1).split(separator: "/")
            if rest.count >= 2 { add(homePath + "/" + rest[0]) }
        }
        // A machine reached by ssh is searched by asking it, not by probing its paths one by one.
        for location in locations where location.sshHost == nil { add(location.localRoot) }
        return roots
    }
}
