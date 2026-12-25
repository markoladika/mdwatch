import Foundation
import MDCore

// What PathResolver may ask the outside world, answered by this Mac. Every call blocks;
// the resolver is run off the main thread.

public struct ResolveProbeAdapter: ResolveProbe {

    private let fs: FileSystemAdapter

    public init(fileSystem: FileSystemAdapter) { self.fs = fileSystem }

    public func exists(_ url: URL) -> Bool { fs.exists(url) }

    public func find(_ fragment: String, in location: Location) -> [URL] {
        fs.find(fragment, in: location)
    }

    /// Spotlight by file name. Given one second; an index that is busy answers nothing
    /// rather than holding everything else up — the strategies after it are waiting.
    public func spotlight(named name: String) -> [URL] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind", isDirectory: false)
        process.arguments = ["-name", name]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) { if process.isRunning { process.terminate() } }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let ignored = ["/Library/", "/node_modules/", "/.Trash/", "/_worktrees/"]
        return (String(data: data, encoding: .utf8) ?? "")
            .split(separator: "\n").map(String.init)
            .filter { ($0 as NSString).lastPathComponent.caseInsensitiveCompare(name) == .orderedSame }
            .filter { path in !ignored.contains { path.contains($0) } }
            .prefix(20).map(URL.file)
    }
}
