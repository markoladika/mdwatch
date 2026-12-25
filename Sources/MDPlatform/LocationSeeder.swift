import Foundation
import MDCore

// Works out a Location from a mount this Mac has already seen, so a machine that is
// already in use needs no setup.
//
//   mount source   //marko@100.64.0.20/dev      -> the mount URL, and the machine's address
//   ~/.ssh/config  Host s20-raw / HostName …89   -> an ssh host that runs commands
//   that machine   which folder share `dev` is   -> the remote root
//
// Anything it cannot find is left empty for the user to fill in. Blocks; run off main.

public enum LocationSeeder {

    public static func discover(mounts: [String: String], existing: [Location],
                                fileSystem: FileSystemAdapter) -> [Location] {
        let hosts = sshHosts()
        var found: [Location] = []

        for (localRoot, stored) in mounts.sorted(by: { $0.key < $1.key })
        where !existing.contains(where: { $0.localRoot == localRoot }) {
            // "//marko@100.64.0.20/dev|smbfs"
            let parts = stored.split(separator: "|").map(String.init)
            guard parts.count == 2, parts[0].hasPrefix("//") else { continue }
            let scheme = parts[1] == "smbfs" ? "smb" : (parts[1] == "afpfs" ? "afp" : parts[1])
            let address = parts[0].dropFirst(2).split(separator: "/", maxSplits: 1).map(String.init)
            guard address.count == 2 else { continue }
            let machine = address[0].split(separator: "@").last.map(String.init) ?? address[0]
            let share = address[1]

            let same = hosts.filter { $0.hostName == machine || $0.names.contains(machine) }
            let runner = same.first { !$0.hasRemoteCommand }?.names.first
            let aliases = Array(Set(same.flatMap(\.names) + [machine])).sorted()
            var remoteRoot: String?
            if let runner {
                remoteRoot = try? fileSystem.transport(to: runner).sharePath(share)
            }
            let name = aliases.filter { $0 != machine }.min { $0.count < $1.count } ?? share
            found.append(Location(name: name, localRoot: localRoot, remoteRoot: remoteRoot,
                                  mountURL: scheme + ":" + parts[0],
                                  sshHost: remoteRoot == nil ? nil : runner, aliases: aliases))
        }
        return found
    }

    struct SSHHost: Equatable {
        var names: [String]
        var hostName: String?
        var hasRemoteCommand = false
    }

    /// The `Host` blocks of an ssh config. Enough of the format for this purpose: names,
    /// HostName, and whether the host is tied to a fixed command (and so cannot run ours).
    static func sshHosts(config: String? = nil) -> [SSHHost] {
        let text = config ?? ((try? String(contentsOf: Paths.home.appendingPathComponent(".ssh/config"), encoding: .utf8)) ?? "")
        var hosts: [SSHHost] = []
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let words = line.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "=" }).map(String.init)
            guard let keyword = words.first?.lowercased(), words.count >= 2 else { continue }
            switch keyword {
            case "host":
                hosts.append(SSHHost(names: words.dropFirst().filter { !$0.contains("*") && !$0.contains("?") }))
            case "hostname":
                if !hosts.isEmpty { hosts[hosts.count - 1].hostName = words[1] }
            case "remotecommand":
                if !hosts.isEmpty { hosts[hosts.count - 1].hasRemoteCommand = words[1].lowercased() != "none" }
            default:
                break
            }
        }
        return hosts.filter { !$0.names.isEmpty }
    }
}
