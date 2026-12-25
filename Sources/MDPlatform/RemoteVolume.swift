import Foundation
import MDCore

// REQ-1730 — files on a network volume need polling, because the kernel never hears
// about a change made on the server.
//
// Measured on an SMB share over Tailscale, 2026-07-29:
//
//   change made THROUGH the mount, from the Mac -> DispatchSource fires
//   change made ON THE SERVER (what an agent does) -> DispatchSource NEVER fires
//   the same server-side change, seen by stat()          -> within ~2s
//
// So the push path is not merely slow for remote writes, it is absent. Anything that
// depends on it — "an agent changed this file" (REQ-111, REQ-1513), reload-on-change —
// is silently dead for every file on a server unless something polls.

public enum RemoteVolume {

    /// True when the path lives on a volume the kernel does not send us events for.
    ///
    /// Asks the filesystem rather than pattern-matching `/Volumes`: a local external
    /// disk is also under `/Volumes` and does not need polling, and a network volume
    /// can be mounted anywhere.
    /// Where a mounted volume came from, and where it is mounted.
    ///
    /// `f_mntfromname` is the string `mount` prints as the source — `//user@host/share`
    /// for SMB. Recording it is what makes reconnection possible: once a volume is gone
    /// the path alone says nothing about which server to ask. REQ-1760.
    public struct Mount: Equatable {
        public let source: String     // //marko@host/dev
        public let point: String      // /Volumes/dev
        public let type: String       // smbfs
        public var isNetwork: Bool { ["smbfs", "nfs", "afpfs", "webdav", "ftp"].contains(type) }
        /// The URL that remounts it. macOS takes the password from the Keychain.
        public var remountURL: URL? {
            guard isNetwork, source.hasPrefix("//") else { return nil }
            let scheme = type == "smbfs" ? "smb" : (type == "afpfs" ? "afp" : type)
            return URL(string: scheme + ":" + source)
        }
    }

    public static func mount(of url: URL) -> Mount? {
        var s = statfs()
        guard statfs(url.path, &s) == 0 else { return nil }
        func cstr<T>(_ value: inout T) -> String {
            withUnsafeBytes(of: &value) { raw in
                String(cString: raw.baseAddress!.assumingMemoryBound(to: CChar.self))
            }
        }
        return Mount(source: cstr(&s.f_mntfromname),
                     point: cstr(&s.f_mntonname),
                     type: cstr(&s.f_fstypename))
    }

    /// Lives in MDCore as `VolumePath.root` so the UI layer can use it without
    /// importing this module. Kept here as the name the platform code already uses.
    public static func volumeRoot(for url: URL) -> String? { VolumePath.root(for: url) }

    public static func isRemote(_ url: URL) -> Bool {
        let keys: Set<URLResourceKey> = [.volumeIsLocalKey, .volumeIsInternalKey]
        guard let values = try? url.resourceValues(forKeys: keys) else {
            // Unreadable is the interesting case: the volume may have gone away. Poll,
            // because polling is what will notice when it comes back.
            return true
        }
        if let local = values.volumeIsLocal { return !local }
        return false
    }
}
