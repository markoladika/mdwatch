// Saving changes only what you changed.
//
// A WYSIWYG engine cannot give back the bytes it was handed: it parses Markdown into a
// document and writes it out again in its own style — list markers, escaping, table
// padding, blank lines. Saving that output rewrites the whole file for a one-word edit.
//
// So the engine's output is never written. Three texts are compared, line by line:
//
//   raw        what is on disk                      (the bytes to preserve)
//   normBefore the engine's version of `raw`        (what it showed before any edit)
//   normAfter  the engine's version now             (after the user's edits)
//
// Where normBefore and normAfter agree, the user changed nothing, and the raw lines are
// kept exactly. Where they differ, the user edited, and the new lines are taken. This is
// a three-way merge in which the "other side" is the file's own original formatting.

const MAX_EDIT_DISTANCE = 2000;

/// What a line SAYS, with how it is written left out.
///
/// The engine rewrites markers, escapes and spacing on most lines of a real file, so
/// comparing lines as written finds almost nothing in common and the two versions cannot
/// be lined up. Compared by their letters and digits alone, `* first_item` and
/// `- first\_item` are the same line — which they are. Lines with no letters or digits
/// (blank lines, rules, table rules) are compared by their punctuation instead.
const key = (line) => {
  const words = line.replace(/[^\p{L}\p{N}]+/gu, "");
  return words ? "w:" + words : "p:" + line.replace(/[\s\\]+/g, "");
};

/// For each line of `a`, the index of the line of `b` it lines up with, or -1.
/// Myers' O(ND) diff: fast when the texts are mostly alike, which these always are.
/// Returns null when they are too different to be worth aligning.
export function alignLines(a, b) {
  const n = a.length, m = b.length;
  const map = new Int32Array(n).fill(-1);

  let head = 0;
  while (head < n && head < m && a[head] === b[head]) { map[head] = head; head++; }
  let tail = 0;
  while (tail < n - head && tail < m - head && a[n - 1 - tail] === b[m - 1 - tail]) {
    map[n - 1 - tail] = m - 1 - tail; tail++;
  }
  const an = n - head - tail, bm = m - head - tail;
  if (an === 0 || bm === 0) return map;

  const max = Math.min(an + bm, MAX_EDIT_DISTANCE);
  const offset = max + 1;
  let v = new Int32Array(2 * max + 3);
  const trace = [];
  let found = -1;

  outer:
  for (let d = 0; d <= max; d++) {
    trace.push(v.slice());
    for (let k = -d; k <= d; k += 2) {
      let x = (k === -d || (k !== d && v[offset + k - 1] < v[offset + k + 1]))
        ? v[offset + k + 1] : v[offset + k - 1] + 1;
      let y = x - k;
      while (x < an && y < bm && a[head + x] === b[head + y]) { x++; y++; }
      v[offset + k] = x;
      if (x >= an && y >= bm) { found = d; break outer; }
    }
  }
  if (found < 0) return null;

  let x = an, y = bm;
  for (let d = found; d > 0; d--) {
    const prev = trace[d];
    const k = x - y;
    const prevK = (k === -d || (k !== d && prev[offset + k - 1] < prev[offset + k + 1])) ? k + 1 : k - 1;
    const prevX = prev[offset + prevK], prevY = prevX - prevK;
    while (x > prevX && y > prevY) { x--; y--; map[head + x] = head + y; }
    x = prevX; y = prevY;
  }
  while (x > 0 && y > 0) { x--; y--; map[head + x] = head + y; }
  return map;
}

/// How the engine's lines (O) correspond to the file's own lines (A).
///
/// Lines that are identical pair up. Between two such pairs lies a gap where the engine
/// reformatted: if the gap has the same number of lines on both sides they pair one to
/// one (a changed bullet, an escaped underscore); otherwise the gap is one block that is
/// kept or replaced whole (collapsed blank lines, a re-flowed table).
///
/// File lines the engine has no line for at all — a closing tag it dropped, say — belong
/// to no segment. They are `unseen`: the user cannot have edited what was never shown, so
/// they are always written back, before the engine line they precede.
///
/// Returns { of, unseen, tail }: for each O line its segment { o1, o2, a1, a2 }; for each
/// O line the [a1, a2) of unseen file lines before it; and the unseen lines after the end.
function segments(toA, oCount, aCount) {
  const of = new Array(oCount);
  const unseen = new Array(oCount).fill(null);
  let o = 0, a = 0;
  while (o < oCount) {
    let next = o;
    while (next < oCount && toA[next] === -1) next++;
    const aNext = next < oCount ? toA[next] : aCount;

    if (next === o) {
      if (aNext > a) unseen[o] = [a, aNext];                       // file lines with no engine line
    } else if (next - o === aNext - a) {
      for (let i = 0; i < next - o; i++) of[o + i] = { o1: o + i, o2: o + i + 1, a1: a + i, a2: a + i + 1 };
    } else {
      const block = { o1: o, o2: next, a1: a, a2: aNext };
      for (let i = o; i < next; i++) of[i] = block;
    }
    if (next < oCount) of[next] = { o1: next, o2: next + 1, a1: aNext, a2: aNext + 1 };
    a = next < oCount ? aNext + 1 : aNext;
    o = next + 1;
  }
  return { of, unseen, tail: [a, aCount] };
}

/// { text, fallback }. `fallback` is true when the texts could not be aligned and the
/// engine's own output had to be used whole — the caller says so rather than hide it.
///
/// `restore` is applied to every line taken from the engine — the hook that undoes
/// whatever was done to the text to make it safe to hand over (engine-safe.js).
export function mergeEdits(raw, normBefore, normAfter, restore = (line) => line) {
  if (normAfter === normBefore) return { text: raw, fallback: false };

  const usesCRLF = raw.includes("\r\n");
  const A = raw.split("\n"), O = normBefore.split("\n"), B = normAfter.split("\n");
  const toA = alignLines(O.map(key), A.map(key));
  const toB = alignLines(O, B);
  if (!toA || !toB) return { text: B.map(restore).join("\n"), fallback: true };

  const { of: segOf, unseen, tail } = segments(toA, O.length, A.length);

  // A segment is untouched when the user left every one of its lines alone and put
  // nothing between them.
  const untouched = (seg) => {
    for (let o = seg.o1; o < seg.o2; o++) {
      if (toB[o] === -1) return false;
      if (o > seg.o1 && toB[o] !== toB[o - 1] + 1) return false;
    }
    return true;
  };
  const verdict = new Map();
  const keep = (seg) => {
    if (!verdict.has(seg)) verdict.set(seg, untouched(seg));
    return verdict.get(seg);
  };

  const out = [];
  const takeB = (b) => out.push(restore(B[b]) + (usesCRLF && b < B.length - 1 ? "\r" : ""));

  let o = 0, b = 0, unseenDone = -1;
  while (o < O.length || b < B.length) {
    // The user's own new lines go in first; then, on reaching an engine line, whatever
    // the file holds before it that the engine never showed.
    const atEngineLine = o < O.length && (toB[o] === b || toB[o] === -1);
    if (atEngineLine && unseenDone < o) {
      unseenDone = o;
      if (unseen[o]) for (let a = unseen[o][0]; a < unseen[o][1]; a++) out.push(A[a]);
    }
    if (o < O.length && toB[o] === b) {
      const seg = segOf[o];
      if (keep(seg)) {
        if (o === seg.o1) for (let a = seg.a1; a < seg.a2; a++) out.push(A[a]);   // the file's own bytes
      } else {
        takeB(b);
      }
      o++; b++;
    } else if (o < O.length && toB[o] === -1) {
      o++;                       // the user removed or rewrote this line
    } else {
      takeB(b); b++;             // a line the user added
    }
  }
  for (let a = tail[0]; a < tail[1]; a++) out.push(A[a]);

  // However the last line was edited, the file ends the way it ended: engines cannot
  // represent trailing newlines at all, so they are never the user's to have removed.
  const ending = /(\r?\n)*$/;
  return { text: out.join("\n").replace(ending, "") + raw.match(ending)[0], fallback: false };
}
