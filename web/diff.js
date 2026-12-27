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

/// Above this many cell comparisons the middle of the two texts is shown as replaced
/// rather than aligned: the table would take hundreds of megabytes.
const LARGEST_TABLE = 6_000_000;

/// [{op:' '|'+'|'-', text, before, after}] — 1-based line numbers on each side.
///
/// Lines the two texts share at the start and at the end are matched directly; only what
/// lies between is aligned. An agent's edit to a long file is usually a few lines.
export function diffLines(a, b) {
  let head = 0;
  while (head < a.length && head < b.length && a[head] === b[head]) head++;
  let tail = 0;
  while (tail < a.length - head && tail < b.length - head &&
         a[a.length - 1 - tail] === b[b.length - 1 - tail]) tail++;

  const rows = [];
  for (let k = 0; k < head; k++) rows.push({ op: " ", text: a[k], before: k + 1, after: k + 1 });

  const am = a.slice(head, a.length - tail), bm = b.slice(head, b.length - tail);
  let i = 0, j = 0;
  if (am.length * bm.length <= LARGEST_TABLE) {
    const table = lcsTable(am, bm);
    while (i < am.length && j < bm.length) {
      if (am[i] === bm[j]) { rows.push({ op: " ", text: am[i], before: head + i + 1, after: head + j + 1 }); i++; j++; }
      else if (table[i + 1][j] >= table[i][j + 1]) { rows.push({ op: "-", text: am[i], before: head + i + 1, after: null }); i++; }
      else { rows.push({ op: "+", text: bm[j], before: null, after: head + j + 1 }); j++; }
    }
  }
  while (i < am.length) rows.push({ op: "-", text: am[i], before: head + i + 1, after: null }), i++;
  while (j < bm.length) rows.push({ op: "+", text: bm[j], before: null, after: head + j + 1 }), j++;

  for (let k = 0; k < tail; k++) {
    rows.push({ op: " ", text: a[a.length - tail + k], before: a.length - tail + k + 1, after: b.length - tail + k + 1 });
  }
  return rows;
}

/// The part of a changed line that differs from its counterpart, as [from, to) — or null
/// when the two lines have too little in common for that to say anything.
export function changedSpan(line, other) {
  let head = 0;
  const shortest = Math.min(line.length, other.length);
  while (head < shortest && line[head] === other[head]) head++;
  let tail = 0;
  while (tail < shortest - head && line[line.length - 1 - tail] === other[other.length - 1 - tail]) tail++;
  if (head + tail < shortest * 0.3) return null;
  return [head, line.length - tail];
}

/// What a person reads to see a change: the changed lines with a little around them, and
/// the unchanged stretches between folded into a count.
///   { added, removed, blocks: [ {skipped: n} | {rows: [{op, text, before, after, span}]} ] }
export function changeView(before, after, context = 3) {
  const rows = diffLines(before.split("\n"), after.split("\n"));

  // A run of removed lines followed by as many added lines is the same lines, edited:
  // mark what differs inside each pair.
  for (let at = 0; at < rows.length; at++) {
    if (rows[at].op !== "-") continue;
    let removed = at;
    while (removed < rows.length && rows[removed].op === "-") removed++;
    let added = removed;
    while (added < rows.length && rows[added].op === "+") added++;
    if (removed - at === added - removed) {
      for (let k = 0; k < removed - at; k++) {
        rows[at + k].span = changedSpan(rows[at + k].text, rows[removed + k].text);
        rows[removed + k].span = changedSpan(rows[removed + k].text, rows[at + k].text);
      }
    }
    at = added - 1;
  }

  const keep = new Array(rows.length).fill(false);
  rows.forEach((row, index) => {
    if (row.op === " ") return;
    for (let k = Math.max(0, index - context); k <= Math.min(rows.length - 1, index + context); k++) keep[k] = true;
  });

  const blocks = [];
  let index = 0;
  while (index < rows.length) {
    let end = index;
    while (end < rows.length && keep[end] === keep[index]) end++;
    blocks.push(keep[index] ? { rows: rows.slice(index, end) } : { skipped: end - index });
    index = end;
  }
  return {
    added: rows.filter((r) => r.op === "+").length,
    removed: rows.filter((r) => r.op === "-").length,
    blocks: rows.some((r) => r.op !== " ") ? blocks : [],
  };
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
