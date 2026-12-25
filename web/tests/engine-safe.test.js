import { test } from "node:test";
import assert from "node:assert/strict";
import { toEngine, restore } from "../engine-safe.js";

test("text without a comment is handed over untouched", () => {
  const text = "# Title\n\nBody with <b>html</b>.\n";
  assert.equal(toEngine(text), text);
});

test("comment brackets are swapped, and restore swaps them back", () => {
  const text = "<!-- v4 · owner: marko. THE MANUAL: every command,\n     and what it does. -->\n# Title\n";
  const safe = toEngine(text);
  assert.ok(!safe.includes("<!--") && !safe.includes("-->"));
  assert.equal(safe.split("\n").map(restore).join("\n"), text);
  assert.equal(safe.split("\n").length, text.split("\n").length, "line for line, so the merge can pair them");
});

test("a comment inside a code fence is left as written", () => {
  const text = "```html\n<!-- shown as code -->\n```\n<!-- real -->\n";
  const safe = toEngine(text).split("\n");
  assert.equal(safe[1], "<!-- shown as code -->");
  assert.ok(!safe[3].includes("<!--"));
});
