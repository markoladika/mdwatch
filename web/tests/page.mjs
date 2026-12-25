// Loads the app's real page in WebKit — the engine the app itself uses — with the bridge
// replaced at the one point where it leaves the page: postMessage. Everything inside the
// page is the shipped code.

import { webkit } from "playwright";
import { fileURLToPath, pathToFileURL } from "node:url";
import path from "node:path";

const RESOURCES = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../../Resources");

export async function openPage() {
  const browser = await webkit.launch();
  const page = await browser.newPage({ viewport: { width: 1100, height: 800 } });
  await page.addInitScript(() => {
    window.__posted = [];
    window.webkit = { messageHandlers: { bridge: { postMessage: (m) => window.__posted.push(m) } } };
  });
  const errors = [];
  page.on("pageerror", (e) => errors.push(String(e)));
  await page.goto(pathToFileURL(path.join(RESOURCES, "index.html")).href);
  await page.waitForFunction(() => window.__posted.some((m) => m.type === "ready"));

  const api = {
    page, errors,
    close: () => browser.close(),

    /// Loads a document the way the host does, and waits for the engine to finish tidying.
    async load(text) {
      await page.evaluate((t) => { window.__posted.length = 0; setBanner(null); setMode("preview"); loadDoc(t); }, text);
      await page.waitForTimeout(300);
      await page.evaluate(() => reportChangeNow());
    },

    /// What a save would write right now.
    async saved() {
      return page.evaluate(() => {
        requestSave();
        const sent = window.__posted.filter((m) => m.type === "saveContent").pop();
        saveRejected();
        return sent.markdown;
      });
    },

    /// The last dirty/clean report the page sent the host.
    async reported() {
      return page.evaluate(() => {
        reportChangeNow();
        return window.__posted.filter((m) => m.type === "dirty" || m.type === "clean").pop().type;
      });
    },

    /// Real keystrokes at the start of the rendered document.
    async typeAtStart(text) {
      await page.evaluate(() => { editor.focus(); editor.moveCursorToStart(); });
      await page.keyboard.type(text);
      await page.waitForTimeout(200);
    },

    /// Real keystrokes at the end of the first rendered block whose text contains `needle`.
    async typeAfter(needle, text) {
      const found = await page.evaluate((n) => {
        const root = document.querySelector(".toastui-editor-ww-container .ProseMirror");
        const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
        for (let node = walker.nextNode(); node; node = walker.nextNode()) {
          const at = node.textContent.indexOf(n);
          if (at < 0) continue;
          const range = document.createRange();
          range.setStart(node, at + n.length);
          range.collapse(true);
          const selection = window.getSelection();
          selection.removeAllRanges();
          selection.addRange(range);
          editor.focus();
          selection.removeAllRanges();
          selection.addRange(range);
          return true;
        }
        return false;
      }, needle);
      if (!found) throw new Error("text not found in the rendered document: " + needle);
      await page.waitForTimeout(50);
      await page.keyboard.type(text);
      await page.waitForTimeout(200);
    },
  };
  return api;
}

/// Lines removed and added between two texts.
export function lineChanges(before, after) {
  const a = before.split("\n"), b = after.split("\n");
  let head = 0;
  while (head < a.length && head < b.length && a[head] === b[head]) head++;
  let tail = 0;
  while (tail < a.length - head && tail < b.length - head && a[a.length - 1 - tail] === b[b.length - 1 - tail]) tail++;
  return { removed: a.slice(head, a.length - tail), added: b.slice(head, b.length - tail), at: head + 1 };
}
