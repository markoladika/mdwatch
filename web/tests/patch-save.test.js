import { test } from "node:test";
import assert from "node:assert/strict";
import { mergeEdits, alignLines } from "../patch-save.js";

const merge = (raw, before, after) => mergeEdits(raw, before, after).text;

// A stand-in for what a WYSIWYG engine does to Markdown: `*` bullets become `-`,
// underscores get escaped, table cells are padded, runs of blank lines collapse.
const normalise = (md) => md
  .replace(/^\* /gm, "- ")
  .replace(/_/g, "\\_")
  .replace(/\n{3,}/g, "\n\n")
  .replace(/^\|(.*)\|$/gm, (row) => row.replace(/ *\| */g, " | ").trim());

const RAW = [
  "# Title", "", "", "* first_item", "* second", "",
  "|a|b|", "|-|-|", "|1|2|", "", "Closing paragraph with snake_case.", "",
].join("\n");

test("no edit gives back the original bytes", () => {
  assert.equal(merge(RAW, normalise(RAW), normalise(RAW)), RAW);
});

test("an edit to one line changes only that line", () => {
  const before = normalise(RAW);
  const after = before.replace("- second", "- second EDITED");
  const out = merge(RAW, before, after).split("\n");
  const raw = RAW.split("\n");
  const changed = raw.map((line, i) => line !== out[i]).filter(Boolean).length;
  assert.equal(out.length, raw.length);
  assert.equal(changed, 1);
  assert.equal(out[4], "- second EDITED");
  assert.equal(out[3], "* first_item", "the neighbour keeps its original marker and underscore");
  assert.equal(out[6], "|a|b|", "the table keeps its original spacing");
});

test("an inserted paragraph leaves everything else alone", () => {
  const before = normalise(RAW);
  const after = before.replace("# Title\n", "# Title\n\nA new paragraph.\n");
  const out = merge(RAW, before, after);
  assert.ok(out.includes("A new paragraph."));
  assert.ok(out.includes("* first_item\n* second"));
  assert.ok(out.includes("|a|b|\n|-|-|\n|1|2|"));
  assert.ok(out.endsWith("Closing paragraph with snake_case.\n"));
});

test("a deleted line is deleted and nothing else moves", () => {
  const before = normalise(RAW);
  const after = before.replace("- second\n", "");
  const out = merge(RAW, before, after);
  assert.ok(!out.includes("second"));
  assert.ok(out.includes("* first_item"));
  assert.ok(out.includes("|a|b|"));
});

test("edits at the very start and the very end", () => {
  const before = normalise(RAW);
  const after = "Preface\n\n" + before + "\nPostscript\n";
  const out = merge(RAW, before, after);
  assert.ok(out.startsWith("Preface\n"));
  assert.ok(out.trimEnd().endsWith("Postscript"));
  assert.ok(out.includes("* first_item"));
});

test("two separate edits each stay local", () => {
  const before = normalise(RAW);
  const after = before.replace("# Title", "# New Title").replace("Closing", "Final");
  const out = merge(RAW, before, after);
  assert.ok(out.startsWith("# New Title\n\n\n* first_item"), "the double blank line survives next to an edit");
  assert.ok(out.includes("|a|b|"));
  assert.ok(out.includes("Final paragraph"));
});

test("CRLF files stay CRLF, including the edited line", () => {
  const raw = "# Title\r\n\r\n* one\r\n* two\r\n";
  const before = "# Title\n\n- one\n- two\n";
  const after = "# Title\n\n- one\n- two EDITED\n";
  assert.equal(merge(raw, before, after), "# Title\r\n\r\n* one\r\n- two EDITED\r\n");
});

test("a file with no final newline keeps none", () => {
  assert.equal(merge("a\nb", "a\nb", "a\nb"), "a\nb");
  assert.equal(merge("a\nb", "a\nb", "a\nB"), "a\nB");
});

test("the file's final newline survives an edit when the engine has dropped it", () => {
  const raw = "# Title\n\nBody\n";
  const before = "# Title\n\nBody";              // engines drop the trailing newline
  assert.equal(merge(raw, before, "# New Title\n\nBody"), "# New Title\n\nBody\n");
  assert.equal(merge(raw + "\n\n", before, "# New Title\n\nBody"), "# New Title\n\nBody\n\n\n");
});

test("editing the last line keeps the blank lines that follow it", () => {
  assert.equal(merge("# tmp\n\n", "# tmp", "# tmp edited"), "# tmp edited\n\n");
});

test("file lines the engine never showed survive an edit right next to them", () => {
  const raw = "<details>\n\nHidden.\n\n</details>\n\nClosing.\n";
  const before = "<details>\n\nHidden.\n\nClosing.";            // the engine dropped </details> and a blank line
  assert.equal(merge(raw, before, before.replace("Closing.", "Closing EDITED.")),
               raw.replace("Closing.", "Closing EDITED."));
  assert.equal(merge(raw, before, before.replace("Hidden.", "Hidden EDITED.")),
               raw.replace("Hidden.", "Hidden EDITED."));
  // Deleting the paragraph after them still leaves the closing tag. (Which of the two
  // blank lines goes with it is not decidable, and does not matter.)
  const afterDelete = merge(raw, before, "<details>\n\nHidden.");
  assert.ok(afterDelete.includes("Hidden.\n") && afterDelete.includes("</details>\n") && !afterDelete.includes("Closing"));
});

test("an empty document that gains text", () => {
  assert.equal(merge("", "", "hello"), "hello");
});

test("texts too different to align fall back to the engine's text and say so", () => {
  const raw = Array.from({ length: 3000 }, (_, i) => "raw " + i).join("\n");
  const before = Array.from({ length: 3000 }, (_, i) => "norm " + i).join("\n");
  const after = before + "\nmore";
  const merged = mergeEdits(raw, before, after);
  assert.equal(merged.fallback, true);
  assert.equal(merged.text, after);
});

test("lines taken from the engine pass through restore; the file's own lines do not", () => {
  const raw = "<!-- note\nmore -->\n\nBody\n";
  const before = "\u2039!-- note\nmore --\u203A\n\nBody\n";
  const undo = (line) => line.split("\u2039!--").join("<!--").split("--\u203A").join("-->");
  assert.equal(mergeEdits(raw, before, before.replace("Body", "Body edited"), undo).text, "<!-- note\nmore -->\n\nBody edited\n");
  assert.equal(mergeEdits(raw, before, before.replace("note", "note edited"), undo).text, "<!-- note edited\nmore -->\n\nBody\n");
});

test("alignment maps unchanged lines across an insertion", () => {
  const map = alignLines(["a", "b", "c"], ["a", "x", "b", "c"]);
  assert.deepEqual(Array.from(map), [0, 2, 3]);
});

test("a large file with one edit is merged quickly", () => {
  const lines = Array.from({ length: 20000 }, (_, i) => (i % 7 === 0 ? "* item_" + i : "line " + i));
  const raw = lines.join("\n");
  const before = normalise(raw);
  const after = before.replace("line 10001", "line 10001 EDITED");
  const started = Date.now();
  const out = merge(raw, before, after);
  assert.ok(Date.now() - started < 1500, "took " + (Date.now() - started) + " ms");
  assert.ok(out.includes("line 10001 EDITED"));
  assert.ok(out.includes("* item_7\n"), "untouched lines keep their original form");
});
