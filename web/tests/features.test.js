// The change view, find, and links — the parts that need no page.

import { test } from "node:test";
import assert from "node:assert/strict";
import { changeView, changedSpan, diffLines, changeBlock } from "../diff.js";
import { findAll } from "../find.js";
import { linkAt, isLinkText, slug, headingLine } from "../links.js";

const lines = (n, prefix = "line ") => Array.from({ length: n }, (_, i) => prefix + (i + 1));

test("a change in the middle of a long file is found with the line numbers of both sides", () => {
  const before = lines(400), after = [...before];
  after[199] = "line 200 edited";
  after.splice(300, 0, "a new line");
  const rows = diffLines(before, after).filter((r) => r.op !== " ");
  assert.deepEqual(rows.map((r) => [r.op, r.before, r.after]),
    [["-", 200, null], ["+", null, 200], ["+", null, 301]]);
});

test("the unified diff an agent is sent is unchanged by aligning only the middle", () => {
  assert.equal(changeBlock("a\nb\nc\nd\ne\nf\n", "a\nb\nc\nD\ne\nf\n"),
    "@@ -2,5 +2,5 @@\n b\n c\n-d\n+D\n e\n f");
});

test("two texts with nothing in common, and very large ones, are still compared", () => {
  assert.equal(diffLines(["a"], ["b"]).map((r) => r.op).join(""), "-+");
  const rows = diffLines(lines(3000, "x"), lines(3000, "y"));
  assert.equal(rows.filter((r) => r.op === "-").length, 3000);
  assert.equal(rows.filter((r) => r.op === "+").length, 3000);
});

test("the change view folds unchanged stretches and counts what changed", () => {
  const before = lines(100), after = [...before];
  after[49] = "line 50 was rewritten";
  const view = changeView(before.join("\n"), after.join("\n"));
  assert.equal(view.added, 1);
  assert.equal(view.removed, 1);
  assert.deepEqual(view.blocks.map((b) => b.skipped ?? b.rows.length), [46, 8, 47]);
});

test("an edited line says which part of it changed", () => {
  const view = changeView("status: draft and waiting\n", "status: final and waiting\n");
  const [removed, added] = view.blocks[0].rows;
  assert.equal(removed.text.slice(...removed.span), "draft");
  assert.equal(added.text.slice(...added.span), "final");
  assert.equal(changedSpan("abc", "xyz"), null);
});

test("no difference is an empty view", () => {
  assert.deepEqual(changeView("same\n", "same\n"), { added: 0, removed: 0, blocks: [] });
});

test("find is not case sensitive and reports every place", () => {
  assert.deepEqual(findAll("Polling, no polling. POLLING", "polling"), [[0, 7], [12, 19], [21, 28]]);
  assert.deepEqual(findAll("abc", ""), []);
  assert.deepEqual(findAll("aaaa", "aa"), [[0, 2], [2, 4]]);
});

test("a path, a path with a line, and a web address are links; ordinary words are not", () => {
  for (const yes of ["docs/PLAN.md", "PLAN.md:42", "~/a/B.markdown#next", "https://example.com/x", "/abs/notes.txt:3-9"]) {
    assert.ok(isLinkText(yes), yes);
  }
  for (const no of ["plan", "main.swift", "md", "a.md.bak"]) assert.ok(!isLinkText(no), no);
});

test("the link under the pointer in a line of source is its target, without the wrapping", () => {
  const line = "See [the plan](../docs/PLAN.md#status) and `notes/A.md:7`, or https://example.com/a.";
  assert.equal(linkAt(line, line.indexOf("PLAN")), "../docs/PLAN.md#status");
  assert.equal(linkAt(line, line.indexOf("A.md")), "notes/A.md:7");
  assert.equal(linkAt(line, line.indexOf("example")), "https://example.com/a");
  assert.equal(linkAt(line, line.indexOf("the plan")), null);
});

test("a heading is found by the name a link gives it, and not inside a code block", () => {
  const md = "# Title\n\n```\n## Next steps\n```\n\n## Next steps: **now**\n\ntext\n";
  assert.equal(slug("Next steps: **now**".replace(/[*_`]/g, "")), "next-steps-now");
  assert.equal(headingLine(md, "next-steps-now"), 7);
  assert.equal(headingLine(md, "missing"), 0);
});
