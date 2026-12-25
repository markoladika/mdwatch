import Foundation

// The greyed rows: Markdown that sits beside a container's files but is not in it.
//
// Pure: given what each folder holds, says what to show. Listing the folders is the
// host's job, off the main thread; this never looks at a disk.

public enum Neighbours {

    /// How many folders of one container are listed, and how many rows are shown.
    public static let folderLimit = 6
    public static let rowLimit = 200

    /// The folders whose contents a container's neighbours come from.
    public static func folders(of container: Container) -> [String] {
        var seen = Set<String>()
        return (container.folders + container.fileFolders)
            .filter { seen.insert($0).inserted }
            .prefix(folderLimit).map { $0 }
    }

    /// Supported files in those folders that the container does not hold, by name.
    public static func of(_ container: Container, listing: [String: [URL]]) -> [URL] {
        let tracked = Set(container.paths)
        var seen = Set<String>()
        return folders(of: container)
            .flatMap { listing[$0] ?? [] }
            .filter { FileTypes.isSupported($0) && !tracked.contains($0.path) && seen.insert($0.path).inserted }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .prefix(rowLimit).map { $0 }
    }
}
