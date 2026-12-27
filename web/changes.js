// The change view: what is different between the document and an earlier version of it.
//
// Read-only, and laid over the document rather than drawn into it, so looking at what an
// agent changed can never itself change the file.

import { changeView } from "./diff.js";

function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text != null) node.textContent = text;
  return node;
}

function summary(view) {
  const parts = [];
  if (view.added) parts.push(`${view.added} added`);
  if (view.removed) parts.push(`${view.removed} removed`);
  return parts.join(", ") || "No difference";
}

/// `ctx`: { current(): the document's text now, pick(id): another version was chosen,
///          reveal(line): go to that line of the document, onClose() }
export function createChanges(panel, ctx) {
  const title = panel.querySelector(".title");
  const select = panel.querySelector("select");
  const count = panel.querySelector(".count");
  const body = panel.querySelector(".body");
  let last = { added: 0, removed: 0, base: "" };

  function row(r) {
    const line = el("div", "row " + (r.op === "+" ? "add" : r.op === "-" ? "del" : "same"));
    line.appendChild(el("span", "n", r.before ?? ""));
    line.appendChild(el("span", "n", r.after ?? ""));
    line.appendChild(el("span", "op", r.op === " " ? "" : r.op));
    const text = el("span", "t");
    if (r.span && r.span[1] > r.span[0]) {
      text.append(r.text.slice(0, r.span[0]), el("mark", null, r.text.slice(r.span[0], r.span[1])), r.text.slice(r.span[1]));
    } else {
      text.textContent = r.text || "\u00A0";
    }
    line.appendChild(text);
    // A line that is in the document now is somewhere to go.
    if (r.after) {
      line.title = "Go to line " + r.after;
      line.addEventListener("click", () => { hide(); ctx.reveal(r.after); });
    }
    return line;
  }

  function draw(base) {
    body.textContent = "";
    if (base == null) {
      count.textContent = "";
      body.appendChild(el("p", "empty",
        "There is no earlier version to compare with yet. MDWatch remembers what a file said each time you open it here, so the next change to it will show."));
      last = { added: 0, removed: 0, base: "" };
      return;
    }
    const view = changeView(base, ctx.current());
    last = { added: view.added, removed: view.removed, base: select.selectedOptions[0]?.textContent || "" };
    count.textContent = summary(view);
    if (!view.blocks.length) body.appendChild(el("p", "empty", "The document is the same as this version."));
    view.blocks.forEach((block) => {
      if (block.rows) block.rows.forEach((r) => body.appendChild(row(r)));
      else body.appendChild(el("div", "skip", `${block.skipped} unchanged line${block.skipped === 1 ? "" : "s"}`));
    });
    const first = body.querySelector(".add, .del");
    if (first) first.scrollIntoView({ block: "center" });
  }

  /// `data`: { name, versions: [{id, label}], baseId, base }. `base` null: nothing earlier.
  function show(data) {
    title.textContent = "Changes in " + data.name;
    select.textContent = "";
    (data.versions || []).forEach((v) => {
      const option = el("option", null, v.label);
      option.value = v.id;
      option.selected = v.id === data.baseId;
      select.appendChild(option);
    });
    panel.querySelector(".against").style.display = (data.versions || []).length ? "" : "none";
    panel.classList.add("shown");
    draw(data.base);
  }

  function hide() {
    if (!panel.classList.contains("shown")) return;
    panel.classList.remove("shown");
    ctx.onClose();
  }

  select.addEventListener("change", () => ctx.pick(select.value));
  panel.querySelector(".close").addEventListener("click", hide);
  panel.addEventListener("keydown", (e) => { if (e.key === "Escape") { e.preventDefault(); hide(); } });

  return {
    show, hide,
    get isShown() { return panel.classList.contains("shown"); },
    get state() { return Object.assign({ shown: panel.classList.contains("shown") }, last); },
  };
}
