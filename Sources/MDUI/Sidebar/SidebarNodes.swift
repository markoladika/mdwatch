import AppKit
import MDCore

// What the outline holds. NSOutlineView compares items by identity, so every row is a
// reference type with stable equality, and one instance is kept per row for the life of
// the view (REQ-1622: handing it structs made every reload produce "new" items, which
// broke expansion and selection).

final class ContainerNode: NSObject {
    let id: UUID
    init(id: UUID) { self.id = id }
    override var hash: Int { id.hashValue }
    override func isEqual(_ object: Any?) -> Bool { (object as? ContainerNode)?.id == id }
}

/// A file row. Identity is (container, path).
final class FileNode: NSObject {
    let url: URL
    let containerID: UUID
    init(url: URL, containerID: UUID) { self.url = url; self.containerID = containerID }
    override var hash: Int { url.path.hashValue ^ containerID.hashValue }
    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? FileNode else { return false }
        return other.url == url && other.containerID == containerID
    }
}

/// A greyed row: a file beside the container's own that is not in it. Click to preview,
/// `+` to add.
final class NeighbourNode: NSObject {
    let url: URL
    let containerID: UUID
    init(url: URL, containerID: UUID) { self.url = url; self.containerID = containerID }
    override var hash: Int { url.path.hashValue ^ containerID.hashValue &* 17 }
    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? NeighbourNode else { return false }
        return other.url == url && other.containerID == containerID
    }
}

/// The file being previewed, when no container shows it as a neighbour.
final class PreviewNode: NSObject {
    let url: URL
    init(url: URL) { self.url = url }
    override var hash: Int { url.path.hashValue &* 13 }
    override func isEqual(_ object: Any?) -> Bool { (object as? PreviewNode)?.url == url }
}

/// A row that is an action rather than a file: "+ Add File", "+ Create File".
final class ActionNode: NSObject {
    enum Kind: Int { case createFile, addFile }
    let kind: Kind
    let containerID: UUID
    init(kind: Kind, containerID: UUID) { self.kind = kind; self.containerID = containerID }
    override var hash: Int { containerID.hashValue &* (31 + kind.rawValue) }
    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? ActionNode else { return false }
        return other.kind == kind && other.containerID == containerID
    }
}

/// One instance per row, reused across reloads.
final class SidebarTree {

    private var containers: [UUID: ContainerNode] = [:]
    private var files: [FileNode: FileNode] = [:]
    private var actions: [ActionNode: ActionNode] = [:]
    private var neighbours: [NeighbourNode: NeighbourNode] = [:]
    private var previews: [String: PreviewNode] = [:]

    /// What each folder holds, as last listed. Filled off the main thread by the sidebar.
    var listing: [String: [URL]] = [:] { didSet { shown.removeAll() } }

    /// The greyed rows per container, worked out once and kept until the listing or the
    /// library changes. The outline asks for a container's children once per ROW, so
    /// working this out each time made a large container sort its folder hundreds of
    /// times on the main thread (measured: repeated stalls with the real library).
    private var shown: [UUID: [NeighbourNode]] = [:]

    /// The library changed: what is greyed has to be worked out again.
    func libraryChanged() { shown.removeAll() }

    func neighbour(_ url: URL, in containerID: UUID) -> NeighbourNode {
        let probe = NeighbourNode(url: url, containerID: containerID)
        if let cached = neighbours[probe] { return cached }
        neighbours[probe] = probe
        return probe
    }

    func neighbourNodes(for container: Container) -> [NeighbourNode] {
        if let cached = shown[container.id] { return cached }
        let nodes = Neighbours.of(container, listing: listing).map { neighbour($0, in: container.id) }
        shown[container.id] = nodes
        return nodes
    }

    func preview(_ url: URL) -> PreviewNode {
        if let cached = previews[url.path] { return cached }
        let node = PreviewNode(url: url)
        previews[url.path] = node
        return node
    }

    func node(for container: Container) -> ContainerNode {
        if let cached = containers[container.id] { return cached }
        let node = ContainerNode(id: container.id)
        containers[container.id] = node
        return node
    }

    func fileNodes(for container: Container) -> [FileNode] {
        container.urls.map { file($0, in: container.id) }
    }

    func file(_ url: URL, in containerID: UUID) -> FileNode {
        let probe = FileNode(url: url, containerID: containerID)
        if let cached = files[probe] { return cached }
        files[probe] = probe
        return probe
    }

    func action(_ kind: ActionNode.Kind, in containerID: UUID) -> ActionNode {
        let probe = ActionNode(kind: kind, containerID: containerID)
        if let cached = actions[probe] { return cached }
        actions[probe] = probe
        return probe
    }

    /// Children of a container, in display order: its files, the greyed files beside
    /// them, then the action rows.
    func children(of container: Container) -> [NSObject] {
        fileNodes(for: container) + neighbourNodes(for: container)
            + [action(.createFile, in: container.id), action(.addFile, in: container.id)]
    }

    /// Drops rows belonging to containers that no longer exist.
    func prune(keeping live: Set<UUID>) {
        containers = containers.filter { live.contains($0.key) }
        files = files.filter { live.contains($0.key.containerID) }
        actions = actions.filter { live.contains($0.key.containerID) }
        neighbours = neighbours.filter { live.contains($0.key.containerID) }
    }
}
