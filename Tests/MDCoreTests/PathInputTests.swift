import XCTest
@testable import MDCore

// One row per way a path arrives. T4.1 of the plan, first half: what the text means.

final class PathInputTests: XCTestCase {

    private func q(_ path: String, host: String? = nil, line: Int? = nil) -> PathQuery {
        PathQuery(path: path, host: host, line: line)
    }

    func testEveryFormAPathArrivesIn() {
        let rows: [(String, PathQuery)] = [
            ("/Users/marko/dev/x/A.md",                          q("/Users/marko/dev/x/A.md")),
            ("  /Users/marko/dev/x/A.md  \n",                    q("/Users/marko/dev/x/A.md")),
            ("~/dev/x/A.md",                                     q("~/dev/x/A.md")),
            ("\"/Users/marko/My Notes/A.md\"",                   q("/Users/marko/My Notes/A.md")),
            ("'/Users/marko/dev/A.md'",                          q("/Users/marko/dev/A.md")),
            ("`hub/platform/plans/APP.md`",                      q("hub/platform/plans/APP.md")),
            ("/Users/marko/My\\ Notes/A.md",                     q("/Users/marko/My Notes/A.md")),
            ("file:///Users/marko/dev/A%20B.md",                 q("/Users/marko/dev/A B.md")),
            ("file://s20/home/marko/dev/A.md",                   q("/home/marko/dev/A.md", host: "s20")),
            ("s20:/home/marko/dev/hub/A.md",                     q("/home/marko/dev/hub/A.md", host: "s20")),
            ("marko@10.0.0.5:/srv/notes/A.md",                   q("/srv/notes/A.md", host: "marko@10.0.0.5")),
            ("s20-raw:~/dev/hub/A.md",                           q("~/dev/hub/A.md", host: "s20-raw")),
            ("ssh://marko@s20/home/marko/dev/A.md",              q("/home/marko/dev/A.md", host: "s20")),
            ("docs/PLAN.md:42",                                  q("docs/PLAN.md", line: 42)),
            ("docs/PLAN.md:42:7",                                q("docs/PLAN.md", line: 42)),
            ("docs/PLAN.md#L42",                                 q("docs/PLAN.md", line: 42)),
            ("`/home/marko/dev/PLAN.md:118`",                    q("/home/marko/dev/PLAN.md", line: 118)),
            ("[the plan](docs/PLAN.md)",                         q("docs/PLAN.md")),
            ("see [the plan](../docs/PLAN.md#L7) for more",      q("../docs/PLAN.md", line: 7)),
            ("mdwatch://open?path=/home/marko/dev/A.md&line=9&host=s20", q("/home/marko/dev/A.md", host: "s20", line: 9)),
            ("mdwatch://open?path=hub%2Fplans%2FAPP.md",         q("hub/plans/APP.md")),
            ("https://gitlab.com/group/repo/-/blob/main/docs/A.md#L10", q("repo/docs/A.md", line: 10)),
            ("https://github.com/owner/repo/blob/main/docs/A.md", q("repo/docs/A.md")),
            ("STATUS.md",                                        q("STATUS.md")),
            ("STATUS.md,",                                       q("STATUS.md")),
            ("(orchestration/agents/prod_lead/STATUS.md)",       q("orchestration/agents/prod_lead/STATUS.md")),
        ]
        for (text, expected) in rows {
            XCTAssertEqual(PathInput.parse(text), expected, "for: \(text)")
        }
    }

    func testNothingUsableIsNil() {
        for text in ["", "   \n  ", "``", "mdwatch://open", "https://example.com/"] {
            XCTAssertNil(PathInput.parse(text), "for: \(text)")
        }
    }

    func testATimeIsNotAHostAndAColonInANameIsKept() {
        XCTAssertEqual(PathInput.parse("notes 12:30.md"), q("notes 12:30.md"))
        XCTAssertNil(PathInput.parse("notes:today.md")?.host)
    }

    func testOnlyTheFirstLineOfAPasteCounts() {
        XCTAssertEqual(PathInput.parse("\n\n  a/b.md  \nrm -rf /\n"), q("a/b.md"))
    }

    func testComponents() {
        XCTAssertEqual(q("~/dev/./x/A.md").components, ["dev", "x", "A.md"])
        XCTAssertEqual(q("/home/marko/A.md").components, ["home", "marko", "A.md"])
    }
}
