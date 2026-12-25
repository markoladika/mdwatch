import XCTest
@testable import MDPlatform

// REQ-1730 — a change made ON A SERVER must reach the app.
//
// The kernel never reports it: DispatchSource fires for writes made through the mount
// and stays silent for writes made on the server. These tests are the guard on the
// polling fallback that covers the difference.

final class RemoteVolumeTests: XCTestCase {

    func testLocalPathIsNotRemote() throws {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("mdw-local.md")
        try "x".write(to: tmp, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tmp) }
        XCTAssertFalse(RemoteVolume.isRemote(tmp), "a local temp file must use the kernel path")
    }

    /// An unreadable path is treated as remote on purpose: polling is what notices a
    /// volume coming back, and the kernel source cannot fire for something not there.
    func testUnreadablePathIsTreatedAsRemote() {
        XCTAssertTrue(RemoteVolume.isRemote(URL(fileURLWithPath: "/Volumes/does-not-exist-\(UUID())/a.md")))
    }
}

/// Integration: needs the SMB share mounted and the server reachable over ssh.
/// Skipped otherwise, so the suite still passes on a machine without them.
final class RemoteWatchIntegrationTests: XCTestCase {

    private let mountPath = "/Volumes/dev"
    private let remoteName = ".mdwatch-integration.md"

    private func ssh(_ command: String) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        p.arguments = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=8", "s20-raw", command]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit()
        return p.terminationStatus == 0
    }

    func testServerSideChangeIsDetected() throws {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: mountPath, isDirectory: &isDir), isDir.boolValue,
              ssh("true") else {
            throw XCTSkip("needs /Volumes/dev mounted and s20-raw reachable")
        }
        let url = URL(fileURLWithPath: "\(mountPath)/\(remoteName)")
        XCTAssertTrue(ssh("printf 'start\\n' > ~/dev/\(remoteName)"))
        defer { _ = ssh("rm -f ~/dev/\(remoteName)") }
        Thread.sleep(forTimeInterval: 2)

        XCTAssertTrue(RemoteVolume.isRemote(url), "the SMB mount must be classified as remote")

        let changed = expectation(description: "server-side change reaches the watcher")
        changed.assertForOverFulfill = false
        let watcher = FileWatcherAdapter()
        watcher.watch(url) { changed.fulfill() }
        defer { watcher.stop() }

        // Give the poll a tick to seed, then change the file where the kernel cannot see it.
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
            _ = self.ssh("printf 'start\\nagent wrote this\\n' > ~/dev/\(self.remoteName)")
        }
        wait(for: [changed], timeout: 25)
    }
}
