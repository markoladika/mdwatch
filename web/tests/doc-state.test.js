import { test } from "node:test";
import assert from "node:assert/strict";
import { DocState } from "../doc-state.js";

const RAW = "# T\n\n* a_b\n";
const NORM = "# T\n\n- a\\_b\n";

test("a loaded document is clean, and its text is the disk's text", () => {
  const s = new DocState();
  s.load(RAW);
  s.fed(RAW, NORM);
  assert.equal(s.fromPreview(NORM), RAW);
  assert.equal(s.isDirty(s.fromPreview(NORM)), false);
});

test("the engine tidying its own output before the user does anything is not an edit", () => {
  const s = new DocState();
  s.load(RAW);
  s.fed(RAW, NORM);
  const tidied = NORM + "\n";
  assert.equal(s.absorbIfUntouched(tidied), true);
  assert.equal(s.isDirty(s.fromPreview(tidied)), false, "still clean — autosave has nothing to write");
});

test("after the user touches the document, a change is an edit — even in the first instant", () => {
  const s = new DocState();
  s.load(RAW);
  s.fed(RAW, NORM);
  s.touch();
  const typed = NORM.replace("# T", "# Tx");
  assert.equal(s.absorbIfUntouched(typed), false);
  assert.equal(s.fromPreview(typed), "# Tx\n\n* a_b\n");
  assert.equal(s.isDirty(s.fromPreview(typed)), true);
});

test("nothing is saved until the host says so", () => {
  const s = new DocState();
  s.load(RAW);
  s.saving("new text");
  assert.equal(s.isDirty("new text"), true, "sent is not saved");
  s.committed();
  assert.equal(s.isDirty("new text"), false);
});

test("a rejected save leaves the document exactly as unsaved as it was", () => {
  const s = new DocState();
  s.load(RAW);
  s.saving("new text");
  s.rejected();
  assert.equal(s.disk, RAW);
  assert.equal(s.isDirty("new text"), true);
});

test("the session base is what was loaded, and a save does not move it", () => {
  const s = new DocState();
  s.load(RAW);
  s.saving("new text");
  s.committed();
  assert.equal(s.session, RAW);
});
