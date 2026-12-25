import XCTest
@testable import MDPlatform
import MDCore

final class FileSystemAdapterTests: XCTestCase {

    private let fs = FileSystemAdapter()

    func testReadsAndWritesRoundTrip() throws {
        let folder = TempFolder()
        let file = folder.write("a.md", "# One\n")
        XCTAssertEqual(try offMain(fs) { try self.fs.read(file) }.get().text, "# One\n")

        _ = try offMain(fs) { try self.fs.write("# Two\n", encoding: FileContents.utf8, to: file) }.get()
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "# Two\n")
    }

    /// B8 — a Latin-1 file opens, and is written back as Latin-1.
    func testALatin1FileKeepsItsEncoding() throws {
        let folder = TempFolder()
        let file = folder.url.appendingPathComponent("latin.md")
        try "caf\u{E9} na\u{EF}ve".data(using: .isoLatin1)!.write(to: file)

        let read = try offMain(fs) { try self.fs.read(file) }.get()
        XCTAssertEqual(read.text, "caf\u{E9} na\u{EF}ve")
        XCTAssertNotEqual(read.encoding, FileContents.utf8)

        _ = try offMain(fs) { try self.fs.write(read.text + "!", encoding: read.encoding, to: file) }.get()
        let bytes = try Data(contentsOf: file)
        XCTAssertNil(String(data: bytes, encoding: .utf8), "still not UTF-8 on disk")
        XCTAssertEqual(String(data: bytes, encoding: String.Encoding(rawValue: read.encoding)), "caf\u{E9} na\u{EF}ve!")
    }

    /// What a network share hands out after a file changed on the server: old text padded
    /// with NULs. Showing it, and later saving it, would corrupt the file.
    func testZeroPaddedDataIsRefusedNotShown() throws {
        let folder = TempFolder()
        let file = folder.url.appendingPathComponent("stale.md")
        try Data("v0\n".utf8 + [UInt8](repeating: 0, count: 20)).write(to: file)

        XCTAssertThrowsError(try offMain(fs) { try self.fs.read(file) }.get()) {
            guard case FileSystemError.unreadable = $0 else { return XCTFail("\($0)") }
        }
    }

    /// A read that never returns costs a message at the deadline, not a hang.
    func testWorkThatDoesNotReturnTimesOutAtItsDeadline() {
        let started = Date()
        let result = offMain(fs, deadline: 0.5) { Thread.sleep(forTimeInterval: 3); return 1 }
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
        guard case .failure(FileSystemError.timedOut) = result else { return XCTFail("\(result)") }
    }

    /// A named pipe is not a document. It is refused at once rather than read.
    func testANamedPipeIsRefusedNotRead() {
        let folder = TempFolder()
        let pipe = folder.fifo("pipe.md")
        let started = Date()
        let result = offMain(fs) { try self.fs.read(pipe) }
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
        guard case .failure = result else { return XCTFail("\(result)") }
    }

    func testStampsOmitMissingFilesAndChangeWhenAFileDoes() throws {
        let folder = TempFolder()
        let a = folder.write("a.md", "one")
        let gone = folder.url.appendingPathComponent("gone.md")

        let first = try offMain(fs) { self.fs.stamps(of: [a, gone]) }.get()
        XCTAssertNotNil(first[a])
        XCTAssertNil(first[gone])

        folder.write("a.md", "one two")
        let second = try offMain(fs) { self.fs.stamps(of: [a]) }.get()
        XCTAssertNotEqual(first[a], second[a])
    }

    func testEverythingLocalSharesOneGroupAndAVolumeHasItsOwn() {
        XCTAssertEqual(fs.transportKey(for: URL.file("/Users/x/a.md")), "local")
        XCTAssertEqual(fs.transportKey(for: URL.file("/Volumes/usb/a.md")), "/Volumes/usb")
    }

    func testAPathInALocationWithAnSSHHostIsRoutedToIt() {
        fs.setLocations([Location(name: "box", localRoot: "/Volumes/box", remoteRoot: "/srv", sshHost: "box-raw")])
        XCTAssertEqual(fs.transportKey(for: URL.file("/Volumes/box/a.md")), "ssh:box-raw")
        XCTAssertEqual(fs.transportKey(for: URL.file("/Volumes/boxer/a.md")), "/Volumes/boxer")
    }
}
