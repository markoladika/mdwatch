// REQ-1615 — where is this selection, in Markdown line numbers?
//
// A WYSIWYG selection returns rendered PLAIN TEXT: "Diagrams render as pictures".
// The source line is "- **User —** Diagrams render as pictures." — same words, different
// characters. So compare on a stripped form of each source line rather than raw text.

/// Remove the syntax that renders invisibly, keep the words.
function plain(line) {
  return line
    .replace(/^\s*#{1,6}\s+/, "")           // heading markers
    .replace(/^\s*[-*+]\s+/, "")            // bullets
    .replace(/^\s*\d+[.)]\s+/, "")          // ordered list
    .replace(/^\s*>\s?/, "")                // quote
    .replace(/!?\[([^\]]*)\]\([^)]*\)/g, "$1")  // links and images -> label
    .replace(/(\*\*\*|\*\*|\*|___|__|_|~~|`)/g, "")
    .replace(/\s+/g, " ")
    .trim()
    .toLowerCase();
}

/// {from, to} 1-based, or null when it cannot be pinned down.
export function locateInMarkdown(selection, markdown) {
  const wanted = selection.split("\n").map(plain).filter(Boolean);
  if (!wanted.length) return null;

  const lines = markdown.split("\n");
  const stripped = lines.map(plain);

  // Candidate starts: source lines containing the selection's first line.
  const first = wanted[0];
  const starts = [];
  stripped.forEach((line, index) => {
    if (line && (line === first || line.includes(first))) starts.push(index);
  });
  if (!starts.length) return null;

  // With several candidates, prefer one whose following lines also match — a
  // multi-line selection disambiguates itself.
  const score = (start) => {
    let matched = 0, cursor = start;
    for (const want of wanted) {
      while (cursor < stripped.length && !stripped[cursor]) cursor++;
      if (cursor < stripped.length &&
          (stripped[cursor] === want || stripped[cursor].includes(want))) { matched++; cursor++; }
      else break;
    }
    return { matched, end: cursor };
  };

  let best = null;
  for (const start of starts) {
    const s = score(start);
    if (!best || s.matched > best.matched) best = { start, ...s };
  }
  if (!best || best.matched === 0) return null;

  // Ambiguous: the first line matches in several places and the selection is one line.
  if (wanted.length === 1 && starts.length > 1) {
    return { from: best.start + 1, to: best.start + 1, ambiguous: true, candidates: starts.length };
  }
  return { from: best.start + 1, to: Math.max(best.start + 1, best.end) };
}
