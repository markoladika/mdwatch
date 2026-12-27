import XCTest
@testable import MDCore

final class SSHTargetTests: XCTestCase {

    private func t(_ destination: String, _ options: [String] = [], path: String? = nil) -> SSHTarget {
        SSHTarget(destination: destination, options: options, path: path)
    }

    func testWhateverIsPastedAboutConnecting() {
        let rows: [(String, SSHTarget)] = [
            ("ssh marko@100.64.0.20",                         t("marko@100.64.0.20")),
            ("  $ ssh marko@server  ",                         t("marko@server")),
            ("marko@server",                                   t("marko@server")),
            ("server",                                         t("server")),
            ("s20-raw",                                        t("s20-raw")),
            ("ssh -p 2222 marko@server",                       t("marko@server", ["-p", "2222"])),
            ("ssh marko@server -p 2222",                       t("marko@server", ["-p", "2222"])),
            ("ssh -p2222 marko@server",                        t("marko@server", ["-p", "2222"])),
            ("ssh -i ~/.ssh/id_ed25519 -p 22 marko@server",    t("marko@server", ["-i", "~/.ssh/id_ed25519", "-p", "22"])),
            ("ssh -J jump.example.com marko@inner",            t("marko@inner", ["-J", "jump.example.com"])),
            ("ssh -A -t -v marko@server",                      t("marko@server")),
            ("ssh://marko@server:2222",                        t("marko@server", ["-p", "2222"])),
            ("marko@server:2222",                              t("marko@server", ["-p", "2222"])),
            ("marko@server:/srv/notes/a.md",                   t("marko@server", path: "/srv/notes/a.md")),
            ("scp marko@server:/srv/notes/a.md .",             t("marko@server", path: "/srv/notes/a.md")),
            ("ssh://marko@server/srv/notes/a.md",              t("marko@server", path: "/srv/notes/a.md")),
            ("server:~/notes/a.md",                            t("server", path: "~/notes/a.md")),
        ]
        for (text, expected) in rows { XCTAssertEqual(SSHTarget.parse(text), expected, "for: \(text)") }
    }

    func testTheNameIsTheMachineWithoutTheUser() {
        XCTAssertEqual(t("marko@100.64.0.20").name, "100.64.0.20")
        XCTAssertEqual(t("server").name, "server")
    }

    /// What is pasted becomes ARGUMENTS to ssh. None of it may be an option ssh would act
    /// on, or anything a shell would.
    func testNothingPastedCanBecomeACommandOrAnOption() {
        for hostile in ["-oProxyCommand=touch /tmp/x", "ssh -o ProxyCommand=evil server; rm -rf ~", "server$(touch x)",
                        "ser ver`id`", "@", "user@", "ssh", "", "  ", "server|cat"] {
            let parsed = SSHTarget.parse(hostile)
            XCTAssertFalse(parsed?.options.contains { $0.hasPrefix("-o") || $0.contains("Proxy") } ?? false, hostile)
            if let parsed {
                XCTAssertFalse(parsed.destination.hasPrefix("-"), hostile)
                XCTAssertNil(parsed.destination.rangeOfCharacter(from: CharacterSet(charactersIn: " ;|$`()&<>\"'")), hostile)
            }
        }
        XCTAssertNil(SSHTarget.parse("-oProxyCommand=touch /tmp/x"))
        XCTAssertEqual(SSHTarget.parse("ssh -o ProxyCommand=evil server; rm -rf ~")?.destination, nil)
    }
}
