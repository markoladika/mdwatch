import Foundation

// A file is being opened: which container does it belong in?
//
// One decision, made in one place, for every way a file can be opened. In order:
//
//   1. It is already tracked                      -> that container.
//   2. Its folder is bound to a container         -> add it there. ("Always open files from here")
//   3. A container already holds its neighbours   -> show it there, greyed, as a preview.
//   4. Nothing knows this folder yet              -> the user's default, from Settings.

public enum PlacementPolicy: String, CaseIterable, Codable {
    /// Make a container named after the folder. The default.
    case containerPerFolder
    /// Just show the file; add nothing.
    case previewOnly
    /// Put everything in the first container (how it used to work).
    case firstContainer

    public var displayName: String {
        switch self {
        case .containerPerFolder: return "Make a container for its folder"
        case .previewOnly:        return "Only preview it"
        case .firstContainer:     return "Add it to the first container"
        }
    }
}

public enum Placement: Equatable {
    /// Nothing to do: it is in this container already.
    case tracked(UUID)
    /// Add it to this container.
    case add(UUID)
    /// Make a container with this name for this folder, and add it.
    case create(name: String, folder: String?)
    /// Show it without adding it — under this container if its neighbours are there.
    case preview(under: UUID?)
}

public enum OpenPlacement {

    public static func decide(_ url: URL, containers: [Container], policy: PlacementPolicy) -> Placement {
        let path = url.path
        let folder = (path as NSString).deletingLastPathComponent

        if let holder = containers.first(where: { $0.paths.contains(path) }) { return .tracked(holder.id) }

        // The nearest bound folder at or above the file's own.
        let bound = containers.flatMap { c in c.folders.map { (c.id, $0) } }
            .filter { Location.isUnder(folder, $0.1) }
            .max { $0.1.count < $1.1.count }
        if let bound { return .add(bound.0) }

        if let neighbour = containers.first(where: { $0.fileFolders.contains(folder) }) {
            return .preview(under: neighbour.id)
        }

        switch policy {
        case .containerPerFolder: return .create(name: containerName(for: folder), folder: folder)
        case .previewOnly:        return .preview(under: nil)
        case .firstContainer:     return containers.first.map { .add($0.id) } ?? .create(name: "Opened", folder: nil)
        }
    }

    /// Folder names that say nothing on their own; the folder above is added.
    private static let generic: Set<String> = ["docs", "doc", "plans", "notes", "memory", "assessments",
                                               "orchestration", "standards", "templates", "src", "content"]

    /// `…/agents/prod_lead` -> "prod_lead" · `…/fleet/plans` -> "fleet plans"
    static func containerName(for folder: String) -> String {
        let parts = folder.split(separator: "/").map(String.init)
        guard let last = parts.last else { return "Files" }
        guard generic.contains(last.lowercased()), parts.count >= 2 else { return last }
        return parts[parts.count - 2] + " " + last
    }
}
