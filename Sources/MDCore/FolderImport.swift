import Foundation

// REQ-1750 — turn a folder of agents into containers.
//
// The shape this exists for:
//
//   orchestration/agents/
//     prod_lead/      AGENT.md  STATUS.md  DECISIONS.md  MEMORY.md …
//     prod_security/  AGENT.md  STATUS.md  …
//
// One container per agent, holding that agent's own Markdown. Nothing is copied or
// moved — a container is a named list of paths (REQ-901), so this is pure bookkeeping.

public struct AgentFolder: Equatable {
    public let name: String
    public let files: [URL]
    public init(name: String, files: [URL]) { self.name = name; self.files = files }
}

public enum FolderImport {

    /// Folders that are scaffolding rather than agents. Matched exactly, lowercased.
    static let ignored: Set<String> = ["_template", "template", ".git", "node_modules", "archive"]

    /// Scans one level down. A subfolder with at least one Markdown file becomes an agent.
    ///
    /// If the folder has no such subfolders but does hold Markdown itself, it is returned
    /// as a single agent named after the folder — so pointing at one agent's directory
    /// works as well as pointing at the parent of all of them.
    public static func scan(_ root: URL, using fs: FileSystemPort) -> [AgentFolder] {
        let children = fs.contents(of: root)

        var agents: [AgentFolder] = []
        for child in children where !ignored.contains(child.lastPathComponent.lowercased()) {
            let files = FileTypes.filter(fs.contents(of: child)).sorted { $0.path < $1.path }
            guard !files.isEmpty else { continue }        // not a directory, or nothing to show
            agents.append(AgentFolder(name: child.lastPathComponent, files: files))
        }

        if agents.isEmpty {
            let own = FileTypes.filter(children).sorted { $0.path < $1.path }
            if !own.isEmpty {
                return [AgentFolder(name: root.lastPathComponent, files: own)]
            }
        }
        return agents.sorted { $0.name < $1.name }
    }
}

extension FolderImport {

    /// REQ-1751 — what a drop should add.
    ///
    /// Files pass through. A folder yields the Markdown it holds, then the Markdown in
    /// its immediate subfolders — one level, the same rule as `scan`, because deeper
    /// recursion drags in build output and archives. Everything lands in ONE container;
    /// for a container per agent, use `scan` + `importAgents`.
    public static func flatten(_ urls: [URL], using fs: FileSystemPort) -> [URL] {
        var out: [URL] = []
        for url in urls {
            let children = fs.contents(of: url)
            if children.isEmpty {
                // A file, or an empty/unreadable directory. Only the former can qualify.
                if FileTypes.isSupported(url) { out.append(url) }
                continue
            }
            out.append(contentsOf: FileTypes.filter(children))
            for child in children where !FileTypes.isSupported(child) {
                out.append(contentsOf: FileTypes.filter(fs.contents(of: child)))
            }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.path).inserted }.sorted { $0.path < $1.path }
    }
}

extension ContainerStore {

    /// Creates a container per agent. Re-importing the same folder tops up the existing
    /// containers rather than duplicating them — `add` already ignores paths it holds,
    /// so this is safe to run again after an agent gains a file.
    @discardableResult
    public func importAgents(_ agents: [AgentFolder]) -> (containers: Int, files: Int) {
        var made = 0, added = 0
        for agent in agents {
            let target: UUID
            if let existing = containers.first(where: { $0.name == agent.name }) {
                target = existing.id
            } else {
                target = createContainer(named: agent.name).id
                made += 1
            }
            added += add(agent.files, to: target)
        }
        return (made, added)
    }
}
