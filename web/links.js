// Links inside a document: which text is one, and which heading a `#name` means.
// What a link points AT is decided by the host (MDCore.DocLink); the page only reports it.

const DOC_PATH = /\.(md|markdown|mdown|mkd|txt)(:\d+(-\d+)?)?(#[^\s#]+)?$/i;
const WEB = /^https?:\/\//i;
const EDGE = /[\s()\[\]<>`"']/;

/// True for text that names a document or a web page: `docs/PLAN.md:42`, `https://…`.
export function isLinkText(text) {
  return DOC_PATH.test(text) || WEB.test(text);
}

/// The link-like word of `line` that `offset` falls in — the target of a Markdown link,
/// a bare path, a URL — or null.
export function linkAt(line, offset) {
  if (offset < 0 || offset > line.length) return null;
  let from = offset, to = offset;
  while (from > 0 && !EDGE.test(line[from - 1])) from--;
  while (to < line.length && !EDGE.test(line[to])) to++;
  const word = line.slice(from, to).replace(/[.,;:!?]+$/, "");
  return word && isLinkText(word) ? word : null;
}

/// How a heading is named in a link. The same rule as MDCore.DocLink.slug.
export function slug(heading) {
  return heading.toLowerCase().replace(/[^\p{L}\p{N} _-]/gu, "").trim().replace(/ /g, "-");
}

/// The 1-based line of the heading a `#name` means, or 0.
export function headingLine(markdown, name) {
  const wanted = slug(name);
  const lines = markdown.split("\n");
  let fenced = false;
  for (let i = 0; i < lines.length; i++) {
    if (/^\s*(```|~~~)/.test(lines[i])) { fenced = !fenced; continue; }
    const heading = !fenced && /^\s{0,3}#{1,6}\s+(.*?)\s*#*\s*$/.exec(lines[i]);
    if (heading && slug(heading[1].replace(/[*_`]/g, "")) === wanted) return i + 1;
  }
  return 0;
}

/// Reports clicks on links. `follow(href)` is told what was clicked.
///
/// Formatted view: a click on a link follows it (⌥-click puts the cursor in it instead);
/// ⌘-click follows a path written as `code`. Source view: ⌘-click on a link or a path.
export function installLinks(follow) {
  document.addEventListener("click", (e) => {
    if (e.altKey || !e.target.closest) return;
    let href = null;
    if (e.target.closest("#app .ProseMirror")) {
      const anchor = e.target.closest("a[href]");
      const code = !anchor && e.metaKey && e.target.closest("code");
      if (anchor) href = anchor.getAttribute("href");
      else if (code && isLinkText(code.textContent.trim())) href = code.textContent.trim();
    } else if (e.metaKey && e.target.closest("#source .cm-line")) {
      const line = e.target.closest(".cm-line");
      const caret = document.caretRangeFromPoint(e.clientX, e.clientY);
      if (caret && line.contains(caret.startContainer)) {
        const before = document.createRange();
        before.setStart(line, 0);
        before.setEnd(caret.startContainer, caret.startOffset);
        href = linkAt(line.textContent, before.toString().length);
      }
    }
    if (!href) return;
    e.preventDefault();
    e.stopPropagation();
    follow(href);
  }, true);
}
