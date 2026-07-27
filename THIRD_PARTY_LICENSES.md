# Third-party licences

MDWatch bundles the following components inside the application. All are
redistributable, and all require their notice to ship with the binary.

Regenerate this file from `web/package.json` and the vendored assets whenever a
dependency is added, not only when one is upgraded.

---

## Toast UI Editor 3.2.2 — MIT

`Resources/toastui-editor-all.min.js`, `Resources/toastui-editor.min.css`
https://github.com/nhn/tui.editor

Copyright (c) NHN Cloud Corp.

> Permission is hereby granted, free of charge, to any person obtaining a copy of this
> software and associated documentation files (the "Software"), to deal in the Software
> without restriction, including without limitation the rights to use, copy, modify, merge,
> publish, distribute, sublicense, and/or sell copies of the Software.

## DOMPurify 2.3.3 — Apache-2.0 OR MPL-2.0

Vendored inside the Toast UI bundle above.
https://github.com/cure53/DOMPurify

Copyright (c) Cure53 and other contributors. Dual licensed under the Apache License
Version 2.0 and the Mozilla Public License Version 2.0.

## CodeMirror 6 — MIT

Bundled into `Resources/cm-markdown.min.js` from `web/`.
https://github.com/codemirror/dev

Includes `@codemirror/view`, `@codemirror/state`, `@codemirror/commands`,
`@codemirror/language`, `@codemirror/lang-markdown`, `@codemirror/autocomplete`,
`@codemirror/lint`, and the nested language modes `@codemirror/lang-html`,
`@codemirror/lang-css`, `@codemirror/lang-javascript` that Markdown fenced blocks pull in.

Copyright (c) by Marijn Haverbeke and others.

## Lezer — MIT

Bundled into `Resources/cm-markdown.min.js`.
https://github.com/lezer-parser

Includes `@lezer/common`, `@lezer/highlight`, `@lezer/markdown`, `@lezer/lr`,
`@lezer/html`, `@lezer/css`, `@lezer/javascript`.

Copyright (c) by Marijn Haverbeke and others.

## style-mod, crelt, w3c-keyname, @marijn/find-cluster-break — MIT

Transitive dependencies of CodeMirror 6, bundled into `Resources/cm-markdown.min.js`.

Copyright (c) Marijn Haverbeke.

---

**Build-time only, not bundled:** `esbuild` (MIT) produces `cm-markdown.min.js` and does not
ship inside the app.

**Verification.** Every licence above was read from the package metadata in the built
bundle, not assumed. All permit redistribution in binary form. All require their notice to
travel with the binary, which is what this file is for.

---

The MIT text is reproduced in full in `LICENSE`. The Apache-2.0 and MPL-2.0 texts are
available at https://www.apache.org/licenses/LICENSE-2.0 and
https://mozilla.org/MPL/2.0/.
