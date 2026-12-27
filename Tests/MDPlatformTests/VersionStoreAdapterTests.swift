import XCTest
@testable import MDPlatform
import MDCore

final class VersionStoreAdapterTests: XCTestCase {

    func testVersionsComeBackAsKeptAndEachFileHasItsOwn() {
        let folder = TempFolder()
        let store = VersionStoreAdapter(directory: folder.url.appendingPathComponent("versions", isDirectory: true))
        let a = URL.file("/some/very/long/path with spaces/a.md"), b = URL.file("/some/b.md")
        XCTAssertEqual(store.versions(of: a), [])
        let first = store.record("old\n", origin: .opened, at: Date(timeIntervalSince1970: 1), of: a)
        XCTAssertNil(first.previous)
        let second = store.record("new — ünïcode\n", origin: .disk, at: Date(timeIntervalSince1970: 5), of: a)
        XCTAssertEqual(second.previous?.text, "old\n")
        let kept = second.all
        XCTAssertEqual(kept.map(\.text), ["new — ünïcode\n", "old\n"])
        XCTAssertEqual(store.versions(of: a), kept)
        XCTAssertEqual(store.versions(of: b), [])
        XCTAssertEqual(VersionStoreAdapter(directory: folder.url.appendingPathComponent("versions", isDirectory: true)).versions(of: a), kept)
    }

    func testSearchReadsLocalFilesAndReportsThisMacsPaths() {
        let folder = TempFolder()
        let a = folder.write("a.md", "# A\n\nthe needle is here\n")
        let b = folder.write("b.md", "nothing\n")
        let fs = FileSystemAdapter()
        let hits = try? offMain(fs) { fs.search("NEEDLE", in: [a, b], limit: 10) }.get()
        XCTAssertEqual(hits, [SearchHit(url: a, line: 3, text: "the needle is here")])
    }
}
