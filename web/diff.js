// REQ-1612 / REQ-1613 — what changed, AND where.
//
// Unified-diff hunks with @@ headers, so the agent is told the line numbers rather
// than having to search for the text. A short LCS over lines; no dependency needed at
// document scale.

const CONTEXT = 2;

function lcsTable(a, b) {
  const table = Array.from({ length: a.length + 1 }, () => new Uint32Array(b.length + 1));
  for (let i = a.length - 1; i >= 0; i--) {
    for (let j = b.length - 1; j >= 0; j--) {
      table[i][j] = a[i] === b[j]
        ? table[i + 1][j + 1] + 1
        : Math.max(table[i + 1][j], table[i][j + 1]);
    }
  }
  return table;
}

/// [{op:' '|'+'|'-', text, before, after}] — 1-based line numbers on each side.
function diffLines(a, b) {
  const table = lcsTable(a, b);
  const rows = [];
  let i = 0, j = 0;
  while (i < a.length && j < b.length) {
    if (a[i] === b[j]) { rows.push({ op: " ", text: a[i], before: i + 1, after: j + 1 }); i++; j++; }
    else if (table[i + 1][j] >= table[i][j + 1]) { rows.push({ op: "-", text: a[i], before: i + 1, after: null }); i++; }
    else { rows.push({ op: "+", text: b[j], before: null, after: j + 1 }); j++; }
  }
  while (i < a.length) rows.push({ op: "-", text: a[i], before: i + 1, after: null }), i++;
  while (j < b.length) rows.push({ op: "+", text: b[j], before: null, after: j + 1 }), j++;
  return rows;
}

/// Unified diff with @@ headers. "" when nothing changed.
export function changeBlock(before, after) {
  const rows = diffLines(before.split("\n"), after.split("\n"));
  if (!rows.some((r) => r.op !== " ")) return "";

  // Group changed rows, each with up to CONTEXT lines either side, merging overlaps.
  const hunks = [];
  let current = null;
  rows.forEach((row, index) => {
    if (row.op === " ") return;
    const from = Math.max(0, index - CONTEXT);
    const to = Math.min(rows.length - 1, index + CONTEXT);
    if (current && from <= current.to + 1) { current.to = Math.max(current.to, to); }
    else { current = { from, to }; hunks.push(current); }
  });

  return hunks.map((hunk) => {
    const slice = rows.slice(hunk.from, hunk.to + 1);
    const beforeLines = slice.filter((r) => r.op !== "+");
    const afterLines = slice.filter((r) => r.op !== "-");
    const beforeStart = beforeLines.length ? beforeLines[0].before : 0;
    const afterStart = afterLines.length ? afterLines[0].after : 0;
    const header = `@@ -${beforeStart},${beforeLines.length} +${afterStart},${afterLines.length} @@`;
    return [header, ...slice.map((r) => r.op + r.text)].join("\n");
  }).join("\n");
}

/// REQ-1613 — a human summary: "3 added, 1 removed, around lines 118-124".
export function changeSummary(before, after) {
  const rows = diffLines(before.split("\n"), after.split("\n"));
  const added = rows.filter((r) => r.op === "+");
  const removed = rows.filter((r) => r.op === "-");
  if (!added.length && !removed.length) return "";

  const touched = [...added.map((r) => r.after), ...removed.map((r) => r.before)]
    .filter((n) => n != null);
  const lo = Math.min(...touched), hi = Math.max(...touched);
  const where = lo === hi ? `line ${lo}` : `lines ${lo}–${hi}`;

  const parts = [];
  if (added.length) parts.push(`${added.length} added`);
  if (removed.length) parts.push(`${removed.length} removed`);
  return `${parts.join(", ")} · ${where}`;
}

/// REQ-1616 — a per-line list of what changed, separate from the hunks.
/// "  118 + text" / "  92 - text". "" when nothing changed.
export function changedLineList(before, after) {
  const rows = diffLines(before.split("\n"), after.split("\n"));
  const changed = rows.filter((r) => r.op !== " ");
  if (!changed.length) return "";
  const width = Math.max(...changed.map((r) => String(r.after ?? r.before).length));
  return changed
    .map((r) => `${String(r.after ?? r.before).padStart(width)} ${r.op} ${r.text}`)
    .join("\n");
}
