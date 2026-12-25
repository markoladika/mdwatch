import Foundation

// REQ-901, REQ-902, REQ-904, REQ-1105 — containers.
//
// A container is a NAMED LIST OF PATHS. It never copies or moves anything;
// removing a container never touches disk (REQ-106, principle P1).
//
// Lives in MDCore so the Tauri host (REQ-601) and the web-layer sidebar (REQ-1201)
// inherit it unchanged.

public struct Container: Codable, Equatable, Identifiable {
    public let id: UUID
    public var name: String
    /// Absolute paths. Order is the user's.
    public var paths: [String]
    /// Folders bound to this container: a file opened from one of them lands here without
    /// asking ("Always open files from this folder here").
    public var folders: [String]

    public init(id: UUID = UUID(), name: String, paths: [String] = [], folders: [String] = []) {
        self.id = id
        self.name = name
        self.paths = paths
        self.folders = folders
    }

    /// Containers saved before folders existed have none.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        paths = try values.decode([String].self, forKey: .paths)
        folders = try values.decodeIfPresent([String].self, forKey: .folders) ?? []
    }

    public var urls: [URL] { paths.map { URL.file($0) } }

    /// The folders this container's files live in, most files first — where its
    /// neighbours are looked for.
    public var fileFolders: [String] {
        var count: [String: Int] = [:]
        var order: [String] = []
        for path in paths {
            let folder = (path as NSString).deletingLastPathComponent
            if count[folder] == nil { order.append(folder) }
            count[folder, default: 0] += 1
        }
        return order.sorted { count[$0]! > count[$1]! }
    }
}

public final class ContainerStore {

    private enum Key {
        static let containers = "containers"
        static let lastSelected = "lastSelected"
        /// v1 flat list, migrated on first launch.
        static let legacyTracked = "trackedFiles"
    }

    private let prefs: PreferencesPort
    public private(set) var containers: [Container] = []

    /// Set when stored containers exist but could not be read. While true the store
    /// REFUSES to persist, so unreadable data is never overwritten (REQ-1515).
    public private(set) var isReadOnlyAfterLoadFailure = false

    /// Surfaced to the user — silent data loss is the worst possible failure here.
    public var onLoadFailure: ((String) -> Void)?

    public init(preferences: PreferencesPort) {
        self.prefs = preferences
        load()
    }

    // MARK: - Persistence

    private func load() {
        // REQ-1515 — three distinct cases. Conflating them is how data gets destroyed.
        guard let json = prefs.string(forKey: Key.containers) else {
            // (a) Nothing stored: first run, or first run after the v1 -> containers
            // change. Fold any flat list into one container and save it.
            let legacy = prefs.stringArray(forKey: Key.legacyTracked) ?? []
            containers = [Container(name: "Files", paths: legacy)]
            persist()
            return
        }

        if let data = json.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([Container].self, from: data) {
            // (b) Stored and readable.
            containers = decoded
            return
        }

        // (c) Stored but UNREADABLE. Do NOT fall back to an empty container and do NOT
        // save — that would replace the user's library with nothing. Go read-only and say so.
        containers = []
        isReadOnlyAfterLoadFailure = true
        onLoadFailure?("""
            Your containers could not be read, so MDWatch is not saving changes to them.
            Nothing has been deleted — the stored data is still on disk untouched.
            """)
    }

    private func persist() {
        guard !isReadOnlyAfterLoadFailure else { return }   // REQ-1515
        guard let data = try? JSONEncoder().encode(containers),
              let json = String(data: data, encoding: .utf8) else { return }
        prefs.setString(json, forKey: Key.containers)
    }

    // MARK: - Containers

    @discardableResult
    public func createContainer(named name: String) -> Container {
        let container = Container(name: uniqueName(from: name))
        containers.append(container)
        persist()
        return container
    }

    public func rename(_ id: UUID, to name: String) {
        guard let i = index(of: id) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        containers[i].name = trimmed
        persist()
    }

    /// Removes the container. Files on disk are untouched.
    public func deleteContainer(_ id: UUID) {
        containers.removeAll { $0.id == id }
        persist()
    }

    /// Names stay distinguishable — "Notes", "Notes 2", "Notes 3".
    private func uniqueName(from base: String) -> String {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? "Untitled" : trimmed
        guard containers.contains(where: { $0.name == name }) else { return name }
        var n = 2
        while containers.contains(where: { $0.name == "\(name) \(n)" }) { n += 1 }
        return "\(name) \(n)"
    }

    // MARK: - Files

    /// Adds supported files (REQ-109), skipping duplicates. Returns how many landed.
    @discardableResult
    public func add(_ urls: [URL], to id: UUID) -> Int {
        guard let i = index(of: id) else { return 0 }
        var added = 0
        for url in FileTypes.filter(urls) where !containers[i].paths.contains(url.path) {
            containers[i].paths.append(url.path)
            added += 1
        }
        if added > 0 { persist() }
        return added
    }

    /// "Always open files from this folder here", on or off.
    public func setBound(_ bound: Bool, folder: String, to id: UUID) {
        guard let i = index(of: id) else { return }
        // A folder answers to one container: binding it here unbinds it elsewhere.
        for j in containers.indices { containers[j].folders.removeAll { $0 == folder } }
        if bound { containers[i].folders.append(folder) }
        persist()
    }

    /// Removes from the list only — never from disk (REQ-106).
    public func remove(_ url: URL, from id: UUID) {
        guard let i = index(of: id) else { return }
        containers[i].paths.removeAll { $0 == url.path }
        persist()
    }

    /// REQ-116 — point a container at a file's new path after a rename.
    ///
    /// Call order matters: move the file on disk FIRST, then this. A store updated
    /// before a failed move points at something that does not exist, which is a worse
    /// state than not having renamed at all.
    public func replacePath(_ old: URL, with new: URL, in id: UUID) {
        guard let i = index(of: id),
              let slot = containers[i].paths.firstIndex(of: old.path) else { return }
        containers[i].paths[slot] = new.path
        if lastSelected?.path == old.path { lastSelected = new }
        persist()
    }

    public func container(_ id: UUID) -> Container? {
        index(of: id).map { containers[$0] }
    }

    private func index(of id: UUID) -> Int? {
        containers.firstIndex { $0.id == id }
    }

    // MARK: - Location labels (REQ-1617)

    /// The shortest trailing path that tells this file apart from the others in the
    /// same container. Usually the parent folder — `prod_llm` for
    /// `…/agents/prod_llm/STATUS.md` — extended only when that is still ambiguous.
    public func locationLabel(for url: URL, in containerID: UUID) -> String {
        guard let container = container(containerID) else { return parentName(url) }
        let siblings = container.urls.filter { $0 != url && $0.lastPathComponent == url.lastPathComponent }
        guard !siblings.isEmpty else { return parentName(url) }

        // Same filename elsewhere in this container: walk up until unique.
        var depth = 1
        while depth < 5 {
            let mine = trailing(url, depth)
            if !siblings.contains(where: { trailing($0, depth) == mine }) { return mine }
            depth += 1
        }
        return url.deletingLastPathComponent().path
    }

    private func parentName(_ url: URL) -> String {
        let parent = url.deletingLastPathComponent().lastPathComponent
        return parent.isEmpty ? "/" : parent
    }

    private func trailing(_ url: URL, _ depth: Int) -> String {
        let parts = url.deletingLastPathComponent().pathComponents.filter { $0 != "/" }
        return parts.suffix(depth).joined(separator: "/")
    }

    // MARK: - Selection (REQ-107)

    public var lastSelected: URL? {
        get { prefs.string(forKey: Key.lastSelected).map { URL.file($0) } }
        set { prefs.setString(newValue?.path, forKey: Key.lastSelected) }
    }
}
