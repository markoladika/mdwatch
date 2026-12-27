// REQ-1502 / REQ-1506 — the raw-Markdown source view.
//
// CodeMirror 6 rather than a <textarea>, so MD mode gets real syntax colouring —
// headings, emphasis, links, code, lists — the way any modern editor shows source.
//
// Bundled offline into Resources/ (REQ-303: no CDN, REQ-301: no network).
// This module is deliberately engine-agnostic: it knows nothing about Toast UI, so it
// survives the Tiptap swap (REQ-711), which has no markdown mode of its own.

import { EditorView, keymap, highlightActiveLine, drawSelection } from "@codemirror/view";
import { EditorState, Compartment } from "@codemirror/state";
import { defaultKeymap, history, historyKeymap } from "@codemirror/commands";
import { markdown } from "@codemirror/lang-markdown";
import { HighlightStyle, syntaxHighlighting } from "@codemirror/language";
import { tags as t } from "@lezer/highlight";

// Colours come from CSS custom properties so the token layer stays the single source
// of truth (REQ-1401) and dark mode needs no second palette here (DM3).
const css = (name, fallback) =>
  getComputedStyle(document.documentElement).getPropertyValue(name).trim() || fallback;

function highlightStyle() {
  const accent = css("--accent-deep", "#6B5AA8");
  const muted = css("--text-muted", "#6D6963");
  const text = css("--text-primary", "#1E1D1B");
  return HighlightStyle.define([
    { tag: t.heading1, color: text, fontWeight: "700", fontSize: "1.25em" },
    { tag: t.heading2, color: text, fontWeight: "700", fontSize: "1.15em" },
    { tag: [t.heading3, t.heading4, t.heading5, t.heading6], color: text, fontWeight: "700" },
    { tag: t.strong, color: text, fontWeight: "700" },
    { tag: t.emphasis, color: text, fontStyle: "italic" },
    { tag: t.strikethrough, color: muted, textDecoration: "line-through" },
    { tag: [t.link, t.url], color: accent, textDecoration: "underline" },
    { tag: [t.monospace], color: accent },
    { tag: t.quote, color: muted, fontStyle: "italic" },
    { tag: t.list, color: accent },
    // The markup itself (#, *, `, -) stays quiet so the content reads first.
    { tag: [t.processingInstruction, t.meta], color: muted },
  ]);
}

function theme(fontSize) {
  return EditorView.theme({
    "&": {
      height: "100%",
      backgroundColor: "var(--surface-raised)",
      color: "var(--text-primary)",
      fontSize: `${fontSize}px`,
    },
    ".cm-scroller": {
      fontFamily: '"SF Mono", ui-monospace, Menlo, monospace',
      lineHeight: "1.6",
      padding: "24px 0 64px",
    },
    ".cm-content": { maxWidth: "var(--measure)", margin: "0 auto", padding: "0 var(--gutter)" },
    ".cm-line": { padding: "0" },
    "&.cm-focused": { outline: "none" },
    ".cm-cursor": { borderLeftColor: "var(--accent-deep)", borderLeftWidth: "2px" },
    ".cm-activeLine": { backgroundColor: "transparent" },
    "&.cm-focused .cm-selectionBackground, .cm-selectionBackground, ::selection": {
      backgroundColor: "var(--accent-line)",
    },
    ".cm-gutters": { display: "none" },
  });
}

const themeSlot = new Compartment();
// The syntax colours are read from the CSS tokens when the style is BUILT, so they are
// rebuilt when the theme changes. Left as built, a view made in light mode kept its dark
// headings and bold text after a switch to dark: dark on dark, unreadable.
const coloursSlot = new Compartment();

export function create(parent, { value = "", fontSize = 13, onChange } = {}) {
  const view = new EditorView({
    parent,
    state: EditorState.create({
      doc: value,
      extensions: [
        history(),
        drawSelection(),
        highlightActiveLine(),
        EditorView.lineWrapping,
        markdown(),
        coloursSlot.of(syntaxHighlighting(highlightStyle())),
        themeSlot.of(theme(fontSize)),
        keymap.of([...defaultKeymap, ...historyKeymap]),
        EditorView.updateListener.of((u) => { if (u.docChanged && onChange) onChange(); }),
      ],
    }),
  });
  return {
    get value() { return view.state.doc.toString(); },
    set value(text) {
      view.dispatch({ changes: { from: 0, to: view.state.doc.length, insert: text } });
    },
    focus() { view.focus(); },
    /// REQ-1605 — the highlighted passage, or "" when nothing is selected.
    selectedText() {
      const r = view.state.selection.main;
      return r.empty ? "" : view.state.doc.sliceString(r.from, r.to);
    },
    /// REQ-1613 — where the selection is, in file line numbers.
    selectionLines() {
      const r = view.state.selection.main;
      if (r.empty) return null;
      return { from: view.state.doc.lineAt(r.from).number,
               to:   view.state.doc.lineAt(r.to).number };
    },
    /// REQ-1614 — screen rect of the selection, for the bubble.
    selectionRect() {
      const r = view.state.selection.main;
      if (r.empty) return null;
      const start = view.coordsAtPos(r.from), end = view.coordsAtPos(r.to);
      if (!start || !end) return null;
      return { left: Math.min(start.left, end.left), right: Math.max(start.right, end.right),
               top: Math.min(start.top, end.top), bottom: Math.max(start.bottom, end.bottom) };
    },
    /// Puts the cursor on a 1-based line and scrolls it into view.
    revealLine(number) {
      const line = view.state.doc.line(Math.max(1, Math.min(number, view.state.doc.lines)));
      view.dispatch({ selection: { anchor: line.from }, effects: EditorView.scrollIntoView(line.from, { y: "center" }) });
      view.focus();
    },
    /// Selects a stretch of the text and scrolls it into view, leaving the focus where
    /// it is (the find bar is typing).
    select(from, to) {
      view.dispatch({ selection: { anchor: from, head: to }, effects: EditorView.scrollIntoView(from, { y: "center" }) });
    },
    /// REQ-1506 — zoom applies to source as well as preview.
    setFontSize(px) { view.dispatch({ effects: themeSlot.reconfigure(theme(px)) }); },
    /// Re-read CSS variables after a theme change (DM10).
    refreshTheme(px) {
      view.dispatch({ effects: [themeSlot.reconfigure(theme(px)),
                                coloursSlot.reconfigure(syntaxHighlighting(highlightStyle()))] });
    },
  };
}

// REQ-1612 — re-exported so the page gets one bundle, one global.
export { changeBlock, changeSummary, changedLineList, changeView } from './diff.js';
export { createFind, findAll } from './find.js';
export { createChanges } from './changes.js';
export { installLinks, linkAt, headingLine, slug } from './links.js';
export { locateInMarkdown } from './locate.js';
export { DocState } from './doc-state.js';
export { mergeEdits } from './patch-save.js';
export { toEngine } from './engine-safe.js';
