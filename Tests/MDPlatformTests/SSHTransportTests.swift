import XCTest
@testable import MDPlatform
import MDCore

// The ssh transport against the real machine. Skipped when s20 cannot be reached, so the
// suite still passes on a Mac without it.
//
// Test files live in ~/dev/s20_shared/mdwatch-test-<pid>/ on s20 and are removed afterwards.

final class SSHTransportTests: XCTestCase {

    private static let host = "s20-raw"
    private let remoteDir = "/home/marko/dev/s20_shared/mdwatch-test-\(ProcessInfo.processInfo.processIdentifier)-\(Int.random(in: 0..<100000))"
    private var ssh: SSHTransport!

    override func setUpWithError() throws {
        // Skipped only when plain ssh cannot reach the machine either. If plain ssh works
        // and the transport does not, that is a failure — a skip here once hid one.
        guard shell("echo up") == "up\n" else { throw XCTSkip("\(Self.host) is not reachable") }
        ssh = SSHTransport(host: Self.host, controlDirectory: Paths.controlSockets)
        try ssh.createDirectory(at: remoteDir)
    }

    override func tearDown() {
        _ = shell("rm -rf '\(remoteDir)'")
    }

    @discardableResult
    private func shell(_ command: String) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh", isDirectory: false)
        p.arguments = ["-o", "BatchMode=yes", "-o", "ConnectTimeout=8", Self.host, command]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        try? p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(data: data, encoding: .utf8) ?? ""
    }

    func testWriteThenReadRoundTripsExactly() throws {
        let path = remoteDir + "/a.md"
        let text = "# Title\n\n- caf\u{E9}\n- `code` and 'quotes' and \"more\" $(not run) ; echo no\n"
        _ = try ssh.write(text, encoding: FileContents.utf8, to: path)
        XCTAssertEqual(try ssh.read(path).text, text)
        XCTAssertEqual(shell("cat '\(path)'"), text, "the bytes on the server are the text")
    }

    /// The reason this transport exists: a write made ON the server is read back at once,
    /// where the mount returned stale, zero-padded data for over ten seconds.
    func testAServerSideInPlaceWriteIsReadImmediately() throws {
        let path = remoteDir + "/a.md"
        _ = try ssh.write("v0\n", encoding: FileContents.utf8, to: path)
        _ = try ssh.read(path)
        shell("printf 'changed in place on the server\\n' > '\(path)'")
        XCTAssertEqual(try ssh.read(path).text, "changed in place on the server\n")
    }

    func testAGuardedWriteLandsWhenTheFileIsWhatWasLoaded() throws {
        let path = remoteDir + "/g.md"
        _ = try ssh.write("base\n", encoding: FileContents.utf8, to: path)
        guard case .wrote = try ssh.write("mine\n", encoding: FileContents.utf8, to: path, ifStill: "base\n") else {
            return XCTFail("refused a write over an unchanged file")
        }
        XCTAssertEqual(shell("cat '\(path)'"), "mine\n")
    }

    func testAGuardedWriteIsRefusedAndWritesNothingWhenSomeoneElseChangedTheFile() throws {
        let path = remoteDir + "/g2.md"
        _ = try ssh.write("base\n", encoding: FileContents.utf8, to: path)
        shell("printf 'theirs\\n' > '\(path)'")
        guard case .refused(let theirs) = try ssh.write("mine\n", encoding: FileContents.utf8, to: path, ifStill: "base\n") else {
            return XCTFail("wrote over someone else's change")
        }
        XCTAssertEqual(theirs.text, "theirs\n")
        XCTAssertEqual(shell("cat '\(path)'"), "theirs\n")
        XCTAssertEqual(shell("ls -A '\(remoteDir)'"), "g2.md\n", "a temporary file was left behind")
    }

    func testAGuardedWriteMakesANewFileAndAcceptsOneThatAlreadyHoldsTheText() throws {
        let path = remoteDir + "/g3.md"
        guard case .wrote = try ssh.write("new\n", encoding: FileContents.utf8, to: path, ifStill: nil) else { return XCTFail("refused a new file") }
        guard case .wrote = try ssh.write("new\n", encoding: FileContents.utf8, to: path, ifStill: "something else") else {
            return XCTFail("refused although the file already holds the text")
        }
        guard case .refused = try ssh.write("other\n", encoding: FileContents.utf8, to: path, ifStill: nil) else {
            return XCTFail("wrote over a file that appeared where there was none")
        }
    }

    func testSearchFindsLinesInTheListedFilesInOneCall() throws {
        _ = try ssh.write("# A\n\nno Polling here\n", encoding: FileContents.utf8, to: remoteDir + "/s1.md")
        _ = try ssh.write("nothing\n", encoding: FileContents.utf8, to: remoteDir + "/s2.md")
        let hits = try ssh.search("polling", in: [remoteDir + "/s1.md", remoteDir + "/s2.md", remoteDir + "/gone.md"], limit: 10)
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.path, remoteDir + "/s1.md")
        XCTAssertEqual(hits.first?.line, 3)
        XCTAssertEqual(hits.first?.text, "no Polling here")
    }

    func testStampsChangeWithTheFileAndOmitWhatIsNotThere() throws {
        let a = remoteDir + "/a.md", gone = remoteDir + "/gone.md"
        _ = try ssh.write("one", encoding: FileContents.utf8, to: a)
        let first = try ssh.stamps(of: [a, gone])
        XCTAssertNotNil(first[a])
        XCTAssertNil(first[gone])
        shell("printf 'one two' > '\(a)'")
        XCTAssertNotEqual(try ssh.stamps(of: [a])[a], first[a])
    }

    /// T2.9 — a save leaves nothing behind but the file: no temp file, no `._` side file.
    func testTwentySavesLeaveOnlyTheFile() throws {
        let path = remoteDir + "/a.md"
        for i in 0..<20 { _ = try ssh.write("save \(i)\n", encoding: FileContents.utf8, to: path) }
        XCTAssertEqual(shell("ls -A '\(remoteDir)'"), "a.md\n")
    }

    func testAWriteKeepsTheFilesPermissions() throws {
        let path = remoteDir + "/a.md"
        shell("printf 'x' > '\(path)' && chmod 640 '\(path)'")
        _ = try ssh.write("y", encoding: FileContents.utf8, to: path)
        XCTAssertEqual(shell("stat -c %a '\(path)'"), "640\n")
    }

    /// T4.9 — a path is data. Whatever it contains, nothing in it is executed.
    func testAHostilePathIsOneLiteralArgument() throws {
        let marker = remoteDir + "/marker"
        for hostile in ["'; touch \(marker); echo '", "$(touch \(marker))", "`touch \(marker)`", "a\ntouch \(marker)\n", "\"; touch \(marker); \""] {
            XCTAssertFalse(try ssh.exists(remoteDir + "/" + hostile))
            _ = try? ssh.read(remoteDir + "/" + hostile)
            _ = try? ssh.find(hostile, under: remoteDir, extensions: ["md"], limit: 5)
        }
        XCTAssertEqual(shell("ls -A '\(remoteDir)'"), "", "nothing was created")
    }

    func testFindLocatesAFileByAFragmentOfItsPath() throws {
        try ssh.createDirectory(at: remoteDir + "/plans/deep")
        _ = try ssh.write("x", encoding: FileContents.utf8, to: remoteDir + "/plans/deep/UNIQUE-NAME.md")
        _ = try ssh.write("x", encoding: FileContents.utf8, to: remoteDir + "/plans/other.txt")
        XCTAssertEqual(try ssh.find("deep/unique", under: remoteDir, extensions: ["md"], limit: 5),
                       [remoteDir + "/plans/deep/UNIQUE-NAME.md"])
    }

    /// The search behind "paste half a path": answered from a kept list, so it does not
    /// wait on a busy server — yet a file made a moment ago is still found.
    func testSearchIsAnsweredFromAKeptListAndStillFindsANewFile() throws {
        let fs = FileSystemAdapter()
        let location = Location(name: "s20", localRoot: "/Volumes/dev", remoteRoot: "/home/marko/dev", sshHost: Self.host)
        fs.setLocations([location])
        let name = "KEPT-LIST-\(Int.random(in: 0..<1_000_000)).md"
        _ = try ssh.write("x", encoding: FileContents.utf8, to: remoteDir + "/" + name)

        let first = offMain(fs, deadline: 30) { fs.find(name, in: location) }
        XCTAssertEqual(try first.get().map(\.lastPathComponent), [name])

        let started = Date()
        let again = offMain(fs, deadline: 30) { fs.find(name, in: location) }
        XCTAssertEqual(try again.get().count, 1)
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.3, "the second search must not walk the server again")

        // made after the list was fetched: one more walk finds it
        let newer = "NEWER-\(Int.random(in: 0..<1_000_000)).md"
        Thread.sleep(forTimeInterval: 5.2)
        _ = try ssh.write("y", encoding: FileContents.utf8, to: remoteDir + "/" + newer)
        XCTAssertEqual(try offMain(fs, deadline: 30) { fs.find(newer, in: location) }.get().map(\.lastPathComponent), [newer])
    }

    func testTheIndexListsMarkdownUnderARootAndArrivesQuickly() throws {
        try ssh.createDirectory(at: remoteDir + "/a/b")
        try ssh.createDirectory(at: remoteDir + "/node_modules/x")
        for path in ["/one.md", "/a/two.markdown", "/a/b/three.md", "/a/skip.png", "/node_modules/x/no.md", "/.hidden.md"] {
            _ = try ssh.write("x", encoding: FileContents.utf8, to: remoteDir + path)
        }
        XCTAssertEqual(Set(try ssh.index(under: remoteDir, extensions: FileTypes.markdown)),
                       [remoteDir + "/one.md", remoteDir + "/a/two.markdown", remoteDir + "/a/b/three.md"])

        // the real thing: thousands of files, and it must not take the line for ten seconds
        let started = Date()
        let all = try ssh.index(under: "/home/marko/dev", extensions: FileTypes.markdown)
        XCTAssertGreaterThan(all.count, 1000)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5, "\(all.count) files")
    }

    /// The list survives a relaunch: a new app answers at once from what the last one kept.
    func testTheKeptListAnswersAFreshAppWithoutAskingTheMachine() throws {
        // Short on purpose: ssh's connection socket lives here too, and a socket path
        // may not be longer than about a hundred characters.
        let folder = URL(fileURLWithPath: "/tmp/mdwk-\(Int.random(in: 0..<1_000_000))", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let location = Location(name: "s20", localRoot: "/Volumes/dev", remoteRoot: "/home/marko/dev", sshHost: Self.host)
        let name = "KEPT-ON-DISK-\(Int.random(in: 0..<1_000_000)).md"
        _ = try ssh.write("x", encoding: FileContents.utf8, to: remoteDir + "/" + name)

        let first = FileSystemAdapter(controlDirectory: folder)
        first.setLocations([location])
        XCTAssertEqual(try offMain(first, deadline: 30) { first.find(name, in: location) }.get().count, 1)

        let relaunched = FileSystemAdapter(controlDirectory: folder)
        relaunched.setLocations([location])
        let started = Date()
        let again = try offMain(relaunched, deadline: 30) { relaunched.find(name, in: location) }.get()
        XCTAssertEqual(again.map(\.lastPathComponent), [name])
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.3, "a relaunched app must answer from the kept list")
    }

    func testListMoveDelete() throws {
        _ = try ssh.write("x", encoding: FileContents.utf8, to: remoteDir + "/a.md")
        XCTAssertEqual(try ssh.contents(of: remoteDir), [remoteDir + "/a.md"])
        try ssh.move(remoteDir + "/a.md", to: remoteDir + "/b.md")
        XCTAssertTrue(try ssh.exists(remoteDir + "/b.md"))
        XCTAssertThrowsError(try ssh.move(remoteDir + "/b.md", to: remoteDir + "/b.md"))
        try ssh.delete(remoteDir + "/b.md")
        XCTAssertFalse(try ssh.exists(remoteDir + "/b.md"))
    }

    func testAnErrorOnTheServerIsAnErrorHereNotASilentEmptyRead() {
        XCTAssertThrowsError(try ssh.read(remoteDir + "/not-there.md")) {
            guard case FileSystemError.remote = $0 else { return XCTFail("\($0)") }
        }
    }

    func testAHostThatCannotBeReachedSaysSoQuickly() {
        let nowhere = SSHTransport(host: "mdwatch-no-such-host.invalid", controlDirectory: Paths.controlSockets)
        let started = Date()
        XCTAssertThrowsError(try nowhere.read("/tmp/a.md")) { XCTAssertTrue($0 is SSHTransport.Unreachable, "\($0)") }
        XCTAssertLessThan(Date().timeIntervalSince(started), 8)
    }
}
