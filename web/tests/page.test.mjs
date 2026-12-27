// The real page in WebKit: what the user sees and what a save would write.
// Run with `npm run test:page` (needs Playwright's WebKit).

import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { openPage, lineChanges } from "./page.mjs";

let page;
before(async () => { page = await openPage(); });
after(async () => { await page.close(); });

const DOC = [
  "---", "title: Sample", "tags: [a, b]", "---", "",
  "# Sample_document", "",
  "<!-- v4 · 2026-08-11 · owner: someone. A comment that", "     runs over two lines. -->", "",
  "Intro paragraph with snake_case and a * star.", "",
  "* bullet one", "* bullet two", "    * nested with `code`", "",
  "1. first", "2. second", "",
  "| Name | Value |", "|:-----|------:|", "| a_b  |     1 |", "| c    |    22 |", "",
  "```python", "def f(x):", "    return x * 2   # <!-- not a comment -->", "```", "",
  "<details><summary>More</summary>", "", "Hidden text.", "", "</details>", "",
  "Closing paragraph.", "",
].join("\n");

test("a document with front matter, a multi-line comment, a table and code opens in the formatted view", async () => {
  await page.load(DOC);
  assert.deepEqual(page.errors, []);
  assert.equal(await page.page.evaluate(() => currentMode), "preview");
  assert.equal(await page.reported(), "clean");
});

test("T3.1 — saving with no edit writes the file's own bytes", async () => {
  await page.load(DOC);
  assert.equal(await page.saved(), DOC);
});

test("T3.5 — an edit next to each construct leaves the construct's bytes alone", async () => {
  for (const [needle, construct] of [
    ["Intro paragraph", ["<!-- v4 · 2026-08-11 · owner: someone. A comment that", "     runs over two lines. -->"]],
    ["Intro paragraph", ["---", "title: Sample", "tags: [a, b]", "---"]],
    ["bullet two", ["* bullet one", "    * nested with `code`"]],
    ["Closing paragraph", ["| Name | Value |", "|:-----|------:|", "| a_b  |     1 |", "| c    |    22 |"]],
    ["Closing paragraph", ["```python", "def f(x):", "    return x * 2   # <!-- not a comment -->", "```"]],
    ["Closing paragraph", ["<details><summary>More</summary>", "</details>"]],
  ]) {
    await page.load(DOC);
    await page.typeAfter(needle, " EDITED");
    const out = await page.saved();
    assert.ok(out.includes(needle + " EDITED"), `edit after "${needle}" was not written`);
    for (const line of construct) assert.ok(out.split("\n").includes(line), `changed: ${line}`);
    const change = lineChanges(DOC, out);
    assert.equal(change.removed.length, 1, JSON.stringify(change));
    assert.equal(change.added.length, 1, JSON.stringify(change));
  }
});

test("editing inside a comment writes real comment brackets back", async () => {
  await page.load(DOC);
  await page.typeAfter("owner: someone", " ELSE");
  const out = await page.saved();
  assert.ok(out.includes("<!-- v4 · 2026-08-11 · owner: someone ELSE. A comment that"), out.slice(0, 300));
  assert.ok(!out.includes("\u2039") && !out.includes("\u203A"));
});

test("T3.4 — keys typed the instant a document loads are unsaved work, not swallowed", async () => {
  await page.page.evaluate((t) => { window.__posted.length = 0; loadDoc(t); editor.focus(); editor.moveCursorToEnd(); }, "# Fast\n\nBody\n");
  await page.page.keyboard.type("X");            // no wait at all after the load
  await page.page.waitForTimeout(400);
  assert.equal(await page.reported(), "dirty");
  assert.ok((await page.saved()).includes("BodyX"));
});

test("T3.3 — a document that is only opened never reports unsaved, whatever the engine tidies", async () => {
  await page.page.evaluate((t) => { window.__posted.length = 0; loadDoc(t); }, DOC);
  await page.page.waitForTimeout(1500);
  const reports = await page.page.evaluate(() => window.__posted.filter((m) => m.type === "dirty").length);
  assert.equal(reports, 0);
});

test("the source view shows the file's own text, and an edit made in preview carries over", async () => {
  await page.load(DOC);
  await page.page.evaluate(() => setMode("markdown"));
  assert.equal(await page.page.evaluate(() => source.value), DOC);
  await page.page.evaluate(() => setMode("preview"));
  assert.equal(await page.reported(), "clean");

  await page.typeAfter("Closing paragraph", " EDITED");
  await page.page.evaluate(() => setMode("markdown"));
  assert.equal(await page.page.evaluate(() => source.value), DOC.replace("Closing paragraph.", "Closing paragraph EDITED."));
  assert.equal(await page.reported(), "dirty");
  await page.page.evaluate(() => setMode("preview"));
});

test("a save is not 'saved' until the host confirms it, and a rejected one stays unsaved", async () => {
  await page.load("# A\n\nBody\n");
  await page.typeAfter("Body", " more");
  await page.page.evaluate(() => requestSave());
  assert.equal(await page.reported(), "dirty");
  await page.page.evaluate(() => saveRejected());
  assert.equal(await page.reported(), "dirty");
  await page.page.evaluate(() => { requestSave(); saveCommitted(); });
  assert.equal(await page.reported(), "clean");
});

test("when the engine cannot take a document, the source is shown instead of nothing", async () => {
  await page.page.evaluate(() => {
    window.__realSet = editor.setMarkdown.bind(editor);
    editor.setMarkdown = (t, c) => { if (t.includes("POISON")) throw new Error("engine refused"); return window.__realSet(t, c); };
  });
  await page.load("# Title\n\nPOISON\n");
  assert.equal(await page.page.evaluate(() => currentMode), "markdown");
  assert.equal(await page.page.evaluate(() => source.value), "# Title\n\nPOISON\n");
  assert.ok((await page.page.evaluate(() => document.querySelector("#banner .text").textContent)).includes("source"));
  assert.equal(await page.saved(), "# Title\n\nPOISON\n");

  await page.load("# Fine\n");                        // the next document gets the formatted view back
  assert.equal(await page.page.evaluate(() => currentMode), "preview");
  await page.page.evaluate(() => { editor.setMarkdown = window.__realSet; });
});

test("after a switch to dark, headings in the source view are light, not dark on dark", async () => {
  await page.page.evaluate(() => setTheme("light", false));
  await page.load("# Heading\n\n**bold** text\n");
  await page.page.evaluate(() => { setMode("markdown"); setTheme("dark", true); });
  await page.page.waitForTimeout(200);
  const colours = await page.page.evaluate(() =>
    Array.from(document.querySelectorAll("#source .cm-line span")).map((s) => getComputedStyle(s).color));
  const brightness = (rgb) => rgb.match(/\d+/g).slice(0, 3).reduce((a, n) => a + Number(n), 0) / 3;
  assert.ok(colours.length > 0);
  for (const colour of colours) assert.ok(brightness(colour) > 110, "too dark on a dark page: " + colour);
  await page.page.evaluate(() => { setTheme("light", false); setMode("preview"); });
});

test("home page: the Start buttons share one row, and so do the shortcuts", async () => {
  await page.page.evaluate(() => { setBanner(null); clearDoc(); });
  for (const selector of ["#home .actions button", "#home .keys span"]) {
    const tops = await page.page.evaluate((s) =>
      Array.from(document.querySelectorAll(s)).map((e) => Math.round(e.getBoundingClientRect().top)), selector);
    assert.ok(tops.length >= 5, selector);
    assert.equal(new Set(tops).size, 1, `${selector} is on ${new Set(tops).size} rows: ${tops}`);
  }
  // narrow window: they may wrap, but nothing is cut off and no label breaks
  await page.page.setViewportSize({ width: 520, height: 800 });
  const cut = await page.page.evaluate(() => Array.from(document.querySelectorAll("#home .actions button, #home .keys span"))
    .filter((e) => e.getBoundingClientRect().right > window.innerWidth || e.getBoundingClientRect().height > 40).length);
  assert.equal(cut, 0);
  await page.page.setViewportSize({ width: 1100, height: 800 });
});

test("the status strip takes its own room instead of covering the document", async () => {
  await page.load("# A\n\nBody\n");
  const before = await page.page.evaluate(() => document.getElementById("app").getBoundingClientRect().top);
  await page.page.evaluate(() => setBanner({ kind: "info", text: "Reloaded" }));
  const strip = await page.page.evaluate(() => document.getElementById("banner").getBoundingClientRect().bottom);
  const during = await page.page.evaluate(() => document.getElementById("app").getBoundingClientRect().top);
  assert.ok(during >= strip - 1, `document starts at ${during}, strip ends at ${strip}`);
  await page.page.evaluate(() => setBanner(null));
  assert.equal(await page.page.evaluate(() => document.getElementById("app").getBoundingClientRect().top), before);
});

test("the status strip shows, offers its actions, and reports a press", async () => {
  await page.load("# A\n");
  await page.page.evaluate(() => setBanner({ kind: "conflict", text: "changed on disk", theirs: "# B\n",
    actions: [{ id: "showDiff", title: "Show Diff" }, { id: "keepMine", title: "Keep Mine", primary: true }] }));
  await page.page.click("#banner button:has-text('Show Diff')");
  assert.ok((await page.page.textContent("#banner pre")).includes("-# B"));
  await page.page.click("#banner button:has-text('Keep Mine')");
  assert.deepEqual(await page.page.evaluate(() => window.__posted.filter((m) => m.type === "banner").pop()), { type: "banner", action: "keepMine" });
  await page.page.evaluate(() => setBanner(null));
});

// ------------------------------------------------------------- find, changes, links

const LINKS = [
  "# Links", "",
  "See [the plan](docs/PLAN.md#status) and [the site](https://example.com/).", "",
  "A path in code: `notes/A.md:7` and the word polling.", "",
  "## Status", "", "Polling is gone. No polling anywhere.", "",
].join("\n");

test("find counts every match, marks them without touching the document, and steps through them", async () => {
  await page.load(LINKS);
  await page.page.evaluate(() => automationFind("polling"));
  let state = await page.page.evaluate(() => findBar.state);
  assert.deepEqual(state, { open: true, query: "polling", count: 3, index: 0 });
  assert.equal(await page.page.evaluate(() => CSS.highlights.get("mdw-find").size), 3);
  await page.page.evaluate(() => { findBar.next(); findBar.next(); findBar.next(); findBar.previous(); });
  state = await page.page.evaluate(() => findBar.state);
  assert.equal(state.index, 2);
  assert.equal(await page.reported(), "clean");
  assert.equal(await page.saved(), LINKS);
  await page.page.evaluate(() => findBar.close());
  assert.equal(await page.page.evaluate(() => CSS.highlights.has("mdw-find")), false);
});

test("typing in the find box is not an edit to the document", async () => {
  await page.load(LINKS);
  await page.page.evaluate(() => showFind());
  await page.page.keyboard.type("status");
  await page.page.waitForTimeout(200);
  assert.equal((await page.page.evaluate(() => findBar.state)).count, 1);
  assert.equal(await page.page.evaluate(() => doc.touched), false);
  assert.equal(await page.reported(), "clean");
  await page.page.keyboard.press("Escape");
  assert.equal(await page.page.evaluate(() => findBar.isOpen), false);
});

test("find works in the source view, where a match is selected", async () => {
  await page.load(LINKS);
  await page.page.evaluate(() => { setMode("markdown"); automationFind("POLLING"); findBar.next(); });
  const state = await page.page.evaluate(() => findBar.state);
  assert.equal(state.count, 3);
  assert.equal(state.index, 1);
  assert.equal(await page.page.evaluate(() => source.selectedText()), "Polling");
  await page.page.evaluate(() => { findBar.close(); setMode("preview"); });
});

test("the change view shows what differs from an earlier version, and a click goes to the line", async () => {
  const before = LINKS.replace("Polling is gone.", "Polling every 2 seconds.");
  await page.load(LINKS);
  await page.page.evaluate((base) => showChanges({ name: "Links.md", baseId: "v1", base,
    versions: [{ id: "v1", label: "today 14:02 · opened" }, { id: "v0", label: "yesterday · opened" }] }), before);
  const shown = await page.page.evaluate(() => ({
    state: changesPanel.state,
    removed: document.querySelector("#changes .row.del .t").textContent,
    added: document.querySelector("#changes .row.add .t").textContent,
    marked: document.querySelector("#changes .row.add mark").textContent,
    options: document.querySelectorAll("#changes option").length,
  }));
  assert.deepEqual(shown.state, { shown: true, added: 1, removed: 1, base: "today 14:02 · opened" });
  assert.equal(shown.removed, "Polling every 2 seconds. No polling anywhere.");
  assert.equal(shown.added, "Polling is gone. No polling anywhere.");
  assert.equal(shown.marked, "is gone");
  assert.equal(shown.options, 2);

  await page.page.evaluate(() => { window.__posted.length = 0; });
  await page.page.selectOption("#changes select", "v0");
  assert.deepEqual(await page.page.evaluate(() => window.__posted.find((m) => m.type === "changes")),
    { type: "changes", action: "pick", id: "v0" });

  await page.page.click("#changes .row.add");
  assert.equal(await page.page.evaluate(() => changesPanel.isShown), false);
  assert.equal(await page.reported(), "clean");
  assert.equal(await page.saved(), LINKS);
});

test("with no earlier version the change view says so", async () => {
  await page.load(LINKS);
  await page.page.evaluate(() => showChanges({ name: "Links.md", versions: [], base: null }));
  assert.match(await page.page.evaluate(() => document.querySelector("#changes .empty").textContent), /no earlier version/);
  await page.page.keyboard.press("Escape");
  assert.equal(await page.page.evaluate(() => changesPanel.isShown), false);
});

test("a click on a link reports it to the host and leaves the document alone; a path in code needs ⌘", async () => {
  await page.load(LINKS);
  await page.page.evaluate(() => { window.__posted.length = 0; });
  await page.page.click('#app .ProseMirror a[href="docs/PLAN.md#status"]');
  await page.page.click("#app .ProseMirror code");
  await page.page.click("#app .ProseMirror code", { modifiers: ["Meta"] });
  await page.page.click('#app .ProseMirror a[href="https://example.com/"]', { modifiers: ["Alt"] });
  assert.deepEqual(await page.page.evaluate(() => window.__posted.filter((m) => m.type === "link").map((m) => m.href)),
    ["docs/PLAN.md#status", "notes/A.md:7"]);
  assert.equal(await page.reported(), "clean");
});

test("a status strip that names an earlier text says how much differs from it", async () => {
  await page.load(LINKS);
  await page.page.evaluate((since) => setBanner({ kind: "info", text: "Changed since you last saw it:", since,
    actions: [{ id: "showChanges", title: "Show Changes", primary: true }] }), LINKS.replace("## Status", "## State"));
  assert.equal(await page.page.evaluate(() => document.querySelector("#banner .text").textContent),
    "Changed since you last saw it: 1 added, 1 removed · line 7.");
  await page.page.evaluate(() => setBanner(null));
});

test("a heading named in a link is scrolled to", async () => {
  await page.load(LINKS + Array.from({ length: 80 }, (_, i) => `Filler paragraph ${i}.\n`).join("\n") + "\n## The End\n\nLast.\n");
  await page.page.evaluate(() => revealAnchor("the-end"));
  await page.page.waitForTimeout(150);
  const shown = await page.page.evaluate(() => {
    const heading = Array.from(document.querySelectorAll("#app .ProseMirror h2")).pop();
    const box = heading.getBoundingClientRect();
    return { text: heading.textContent, inView: box.top > 0 && box.bottom < window.innerHeight,
             flashed: CSS.highlights.get("mdw-reveal")?.size };
  });
  assert.deepEqual(shown, { text: "The End", inView: true, flashed: 1 });
  assert.equal(await page.reported(), "clean");
});

test("⌘F opens find, and the shortcuts the editor would swallow reach the host by name", async () => {
  await page.load(LINKS);
  await page.page.evaluate(() => { window.__posted.length = 0; editor.focus(); });
  await page.page.keyboard.press("Meta+f");
  assert.equal(await page.page.evaluate(() => findBar.isOpen), true);
  await page.page.keyboard.press("Escape");
  await page.page.evaluate(() => editor.focus());
  for (const keys of ["Meta+[", "Meta+]", "Meta+Shift+D", "Meta+Shift+F"]) await page.page.keyboard.press(keys);
  assert.deepEqual(await page.page.evaluate(() => window.__posted.filter((m) => m.type === "command").map((m) => m.name)),
    ["back", "forward", "showChanges", "searchFiles"]);
  assert.equal(await page.reported(), "clean");
});
