// What the page knows about the open document, apart from any editor widget.
//
// One text is "on disk". The preview editor shows its own normalised version of it, so
// the page keeps the pair it was fed and what the engine made of it, and works out the
// real current text by merging the user's edits back onto the original (patch-save.js).
//
// Nothing here touches the DOM, so it is tested on its own.

import { mergeEdits } from "./patch-save.js";
import { restore } from "./engine-safe.js";

export class DocState {
  constructor() { this.clear(); }

  clear() {
    this.disk = "";             // what is on disk, as far as we know
    this.session = "";          // what was loaded — the base for "what did I change" (REQ-1618)
    this.base = { raw: "", norm: "" };
    this.touched = false;       // has the user done anything since the load?
    this.pending = null;        // text sent for saving, not yet confirmed
    this.fallback = false;      // the last merge could not align and used the engine's text
  }

  /// A document arrived from disk.
  load(raw) {
    this.clear();
    this.disk = raw;
    this.session = raw;
    this.base = { raw, norm: raw };
  }

  /// The preview editor was handed `raw` and this is its own version of it.
  fed(raw, norm) { this.base = { raw, norm }; }

  /// The user typed, pasted, cut, dropped or pressed a formatting control.
  touch() { this.touched = true; }

  /// The preview editor's text changed. Before the user has done anything, that is the
  /// engine still tidying its own output — not an edit — so the base follows it.
  /// Returns true when it was absorbed this way.
  absorbIfUntouched(norm) {
    if (this.touched) return false;
    this.base.norm = norm;
    return true;
  }

  /// The document's real text, given what the preview editor currently holds.
  fromPreview(norm) {
    const merged = mergeEdits(this.base.raw, this.base.norm, norm, restore);
    this.fallback = merged.fallback;
    return merged.text;
  }

  isDirty(text) { return text !== this.disk; }

  // -- saving: nothing counts as saved until the host confirms the bytes are on disk

  saving(text) { this.pending = text; }

  committed() {
    if (this.pending === null) return;
    this.disk = this.pending;
    this.pending = null;
  }

  rejected() { this.pending = null; }
}
