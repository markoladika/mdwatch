#!/usr/bin/env node
// T3.1 / T3.2 — the corpus test.
//
// Every Markdown file in the real containers is loaded into the real page and saved from
// the rendered view. Nothing is written anywhere: the "save" is read back from the bridge.
//
//   no edit      -> the bytes that would be written are the file's own bytes    (must be 100%)
//   one word in  -> the change touches one line                                 (must be >= 95%)
//
// Usage: node tests/corpus.mjs [--extra <folder>] [--limit N]

import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import { openPage, lineChanges } from "./page.mjs";

const args = process.argv.slice(2);
const flag = (name) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : null; };

function containerPaths() {
  try {
    const raw = execFileSync("defaults", ["read", "app.mdwatch.MDWatch", "containers"], { encoding: "utf8" });
    return JSON.parse(raw).flatMap((c) => c.paths);
  } catch { return []; }
}

function extraPaths(folder, limit) {
  const out = [];
  const walk = (dir, depth) => {
    if (out.length >= limit || depth > 6) return;
    let entries = [];
    try { entries = fs.readdirSync(dir, { withFileTypes: true }); } catch { return; }
    for (const e of entries) {
      if (e.name.startsWith(".") || e.name === "node_modules" || e.name === "_worktrees") continue;
      const full = path.join(dir, e.name);
      if (e.isDirectory()) walk(full, depth + 1);
      else if (e.name.endsWith(".md") && out.length < limit) out.push(full);
    }
  };
  walk(folder, 0);
  return out;
}

/// Files on the share are read over ssh: the mount can hand back stale, zero-padded data.
function read(file) {
  try {
    if (file.startsWith("/Volumes/dev/")) {
      const remote = "/home/marko/dev/" + file.slice("/Volumes/dev/".length);
      return execFileSync("ssh", ["-o", "BatchMode=yes", "-o", "ConnectTimeout=6", "-o", "ControlMaster=auto",
        "-o", `ControlPath=${process.env.HOME}/Library/Caches/MDWatch/corpus-%C`, "-o", "ControlPersist=60",
        "s20-raw", "cat", "--", JSON.stringify(remote)], { encoding: "utf8", maxBuffer: 64 << 20, stdio: ["ignore", "pipe", "ignore"] });
    }
    return fs.readFileSync(file, "utf8");
  } catch { return null; }
}

const limit = Number(flag("--limit") || 100000);
const files = [...new Set([...containerPaths(), ...(flag("--extra") ? extraPaths(flag("--extra"), 400) : [])])].slice(0, limit);

const page = await openPage();
const results = { read: 0, unreadable: 0, identical: 0, oneLine: 0, notIdentical: [], notOneLine: [], fallbacks: 0 };
const WORD = "ZQXWORD ";

for (const file of files) {
  const text = read(file);
  if (text === null || text.includes("\u0000") || text.includes("\uFFFD")) { results.unreadable++; continue; }
  results.read++;

  await page.load(text);
  const untouched = await page.saved();
  if (untouched === text) results.identical++;
  else results.notIdentical.push({ file, ...lineChanges(text, untouched) });

  await page.load(text);
  await page.typeAtStart(WORD);
  const edited = await page.saved();
  if (await page.page.evaluate(() => doc.fallback)) results.fallbacks++;
  const change = lineChanges(text, edited);
  const ok = edited.includes(WORD.trim()) && change.removed.length <= 1 && change.added.length <= 1;
  if (ok) results.oneLine++;
  else results.notOneLine.push({ file, ...change });
  process.stdout.write(`\r${results.read}/${files.length}`);
}
await page.close();

const pct = (n) => results.read ? (100 * n / results.read).toFixed(1) + "%" : "n/a";
console.log(`\n\nfiles: ${files.length} listed, ${results.read} read, ${results.unreadable} not reachable or not text`);
console.log(`T3.1 no edit -> byte-identical:      ${results.identical}/${results.read} (${pct(results.identical)})`);
console.log(`T3.2 one word -> one line changed:   ${results.oneLine}/${results.read} (${pct(results.oneLine)})   merge fallbacks: ${results.fallbacks}`);

const show = (label, list) => {
  if (!list.length) return;
  console.log(`\n${label}:`);
  for (const e of list.slice(0, 40)) {
    console.log(`  ${e.file}  (line ${e.at}: -${e.removed.length} +${e.added.length})`);
    e.removed.slice(0, 3).forEach((l) => console.log(`      - ${JSON.stringify(l).slice(0, 150)}`));
    e.added.slice(0, 3).forEach((l) => console.log(`      + ${JSON.stringify(l).slice(0, 150)}`));
  }
};
show("NOT byte-identical with no edit", results.notIdentical);
show("more than one line changed by a one-word edit", results.notOneLine);
if (page.errors.length) console.log("\npage errors:", page.errors.slice(0, 5));

const pass = results.read > 0 && results.identical === results.read && results.oneLine / results.read >= 0.95;
console.log(pass ? "\nPASS" : "\nFAIL");
process.exit(pass ? 0 : 1);
