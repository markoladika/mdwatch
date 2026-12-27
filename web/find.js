// Find in the document that is open.
//
// Nothing in the document is changed to show a match — not its DOM, not its selection in
// the formatted view. Matches are painted with the CSS highlight registry, so the editor
// underneath never learns a search happened and nothing counts as an edit.

/// Where `query` occurs in `text`, whatever the case: [[from, to), …].
export function findAll(text, query) {
  const out = [];
  if (!query) return out;
  const hay = text.toLowerCase(), needle = query.toLowerCase();
  // Lower-casing can change a string's length in a few scripts; then offsets would lie.
  if (hay.length !== text.length || needle.length !== query.length) return out;
  for (let at = hay.indexOf(needle); at !== -1; at = hay.indexOf(needle, at + needle.length)) {
    out.push([at, at + needle.length]);
  }
  return out;
}

const BLOCKS = "p,li,h1,h2,h3,h4,h5,h6,td,th,pre,blockquote";

/// The text under `root` as one string, and which text node each part came from.
function textMap(root) {
  const nodes = [];
  let text = "", lastBlock = null;
  const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
  for (let node = walker.nextNode(); node; node = walker.nextNode()) {
    const block = node.parentElement && node.parentElement.closest(BLOCKS);
    if (nodes.length && block !== lastBlock) text += "\n";      // a match never runs across blocks
    lastBlock = block;
    nodes.push({ node, start: text.length });
    text += node.data;
  }
  return { text, nodes };
}

function rangeFor(map, from, to) {
  const holding = (offset, end) => {
    let lo = 0, hi = map.nodes.length - 1;
    while (lo < hi) {
      const mid = (lo + hi + 1) >> 1;
      if (map.nodes[mid].start < offset || (!end && map.nodes[mid].start === offset)) lo = mid; else hi = mid - 1;
    }
    return map.nodes[lo];
  };
  const first = holding(from, false), last = holding(to, true);
  const range = document.createRange();
  range.setStart(first.node, Math.min(first.node.data.length, from - first.start));
  range.setEnd(last.node, Math.min(last.node.data.length, to - last.start));
  return range;
}

const registry = () => (window.CSS && CSS.highlights && window.Highlight) ? CSS.highlights : null;

/// `ctx`: { mode(): "preview"|"markdown", root(): the formatted view's element,
///          source(): the source editor, onClose() }
export function createFind(bar, ctx) {
  const input = bar.querySelector("input");
  const count = bar.querySelector(".count");
  let ranges = [];        // formatted view: DOM ranges
  let spans = [];         // source view: [from, to) in the text
  let index = -1;

  const total = () => (ctx.mode() === "markdown" ? spans.length : ranges.length);

  function paint() {
    const marks = registry();
    if (marks) {
      marks.delete("mdw-find");
      marks.delete("mdw-find-current");
      if (ranges.length) marks.set("mdw-find", new Highlight(...ranges));
      if (ranges[index]) marks.set("mdw-find-current", new Highlight(ranges[index]));
    }
    count.textContent = !input.value ? "" : total() ? `${index + 1} of ${total()}` : "Not found";
    bar.classList.toggle("none", !!input.value && !total());
  }

  function show() {
    if (index < 0) return;
    if (ctx.mode() === "markdown") { ctx.source().select(spans[index][0], spans[index][1]); return; }
    const range = ranges[index];
    const box = range.getBoundingClientRect();
    if (box.top < 60 || box.bottom > window.innerHeight - 20) {
      (range.startContainer.parentElement || ctx.root()).scrollIntoView({ block: "center" });
    }
  }

  /// Looks again. `keep`: stay on the match that was current, when there still is one.
  function search(keep) {
    const was = keep ? index : -1;
    ranges = []; spans = [];
    const query = input.value;
    if (query && ctx.mode() === "markdown") {
      spans = findAll(ctx.source().value, query);
    } else if (query && ctx.root()) {
      const map = textMap(ctx.root());
      ranges = findAll(map.text, query).map(([from, to]) => rangeFor(map, from, to));
    }
    index = total() ? Math.min(Math.max(was, 0), total() - 1) : -1;
    paint();
  }

  function step(by) {
    search(true);                       // the document may have changed since the last look
    if (!total()) return;
    index = (index + by + total()) % total();
    paint();
    show();
  }

  function open(prefill) {
    bar.classList.add("shown");
    if (prefill && !prefill.includes("\n")) input.value = prefill;
    input.focus();
    input.select();
    search(false);
    show();
  }

  function close() {
    if (!bar.classList.contains("shown")) return;
    bar.classList.remove("shown");
    ranges = []; spans = []; index = -1;
    paint();
    ctx.onClose();
  }

  input.addEventListener("input", () => { search(false); show(); });
  input.addEventListener("keydown", (e) => {
    if (e.key === "Enter") { e.preventDefault(); step(e.shiftKey ? -1 : 1); }
    else if (e.key === "Escape") { e.preventDefault(); close(); }
  });
  bar.querySelector(".prev").addEventListener("click", () => step(-1));
  bar.querySelector(".next").addEventListener("click", () => step(1));
  bar.querySelector(".close").addEventListener("click", close);

  return {
    open, close, next: () => step(1), previous: () => step(-1),
    /// The document was replaced or the view switched: look again, quietly.
    refresh() { if (bar.classList.contains("shown")) search(true); },
    get isOpen() { return bar.classList.contains("shown"); },
    get state() { return { open: bar.classList.contains("shown"), query: input.value, count: total(), index }; },
    /// For the automation door: what typing in the box does.
    type(text) { open(""); input.value = text; search(false); show(); },
  };
}
