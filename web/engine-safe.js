// Markdown the rendering engine cannot take, made safe to show.
//
// Toast UI throws on an HTML comment that is not closed on the line it opens
// (`<!-- v4 · 2026-08-11 · owner: …` at the top of a standards document) — measured
// 2026-12-25 on a real file, which then never appeared at all.
//
// The engine is handed the same text with the comment brackets swapped for look-alikes,
// so the comment shows as ordinary text and can even be edited. On the way back out,
// only lines the user actually changed pass through `restore`; every other line is the
// file's own bytes (patch-save.js), so the swap can never leak into a file.

const OPEN = "\u2039!--", CLOSE = "--\u203A";       // ‹!--  --›
const FENCE = /^\s*(```|~~~)/;

/// The text to hand the engine.
export function toEngine(markdown) {
  if (!markdown.includes("<!--")) return markdown;
  let inFence = false;
  return markdown.split("\n").map((line) => {
    if (FENCE.test(line)) { inFence = !inFence; return line; }
    if (inFence) return line;                         // code is shown as written
    return line.split("<!--").join(OPEN).split("-->").join(CLOSE);
  }).join("\n");
}

/// Undoes `toEngine` on one line that came back from the engine.
export function restore(line) {
  return line.split(OPEN).join("<!--").split(CLOSE).join("-->");
}
