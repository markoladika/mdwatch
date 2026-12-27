# MDWatch

**A Markdown viewer and editor, built around agent notebooks.**

If you run coding agents, you already read their notebooks to know what is happening.
MDWatch keeps the files you care about in one list, wherever they live, and always
rendered… so you read them like documents and change them while the agent is still
working.

macOS · local · no account · nothing leaves your machine.

![MDWatch showing an agent status file, with two projects in the sidebar](docs/screenshot-containers.png)

---

## Why it exists

An IDE is for the engineer. This one is for the product builder.

Reading agent notebooks meant opening an IDE at a repository root, one project at a time,
and editing raw Markdown in a source pane. Then the next agent, another repo, another
window.

What was wanted was small. The files you care about, wherever they live, in one list,
**rendered**, so you read them like documents and change them in place.

The source view is one click away. You just never want to start there.

---

## What it does

**One list, any repository.** A container holds files, not a folder. Pull a spec from one
repository and an agent's notebook from another into the same list. Each row shows where
it came from, so twenty files called `STATUS.md` read as twenty different things. Removing
a file from a container never deletes it from disk.

**Your file changes when you say so.** Nothing is written until you press `⌘S`. No timer,
no save on blur. Autosave exists as a setting and ships switched off.

**Live sync with disk.** Every file in your containers is watched. An external edit reloads
in place, and the sidebar marks what moved while you were elsewhere. Missing files are
marked too.

**Send context, not just text.** Highlight a passage, say what you want done, and MDWatch
assembles the working directory, file path, line numbers and a unified diff. It lands on
your clipboard, and you paste it wherever it belongs.

![The compose sheet, showing the instruction and the exact text that will be copied](docs/screenshot-send.png)

**Rendered by default, source when you want it.** Edit formatted text without a split pane,
and flip to the Markdown source with syntax colouring from the toolbar.

![The Markdown source view with syntax colouring](docs/screenshot-source.png)

Plus zoom, a choice between filling the window and a narrow reading column, and light,
dark or whatever the system is doing.

---

## The message it builds

`````
[MDWatch] REQUIREMENTS.md

**Working directory:** `/Users/you/dev/mdwatch`
**File:** `REQUIREMENTS.md`  (absolute: `/Users/you/dev/mdwatch/REQUIREMENTS.md`)
**Where:** 3 added, 1 removed · lines 92–96
**Saved:** 2026-07-26 16:44:02

**Selected text** — lines 118–124

````markdown
#### REQ-712 · Render Mermaid diagrams inline
- **User —** Diagrams in my notes render as pictures, not code blocks.
````

**My changes** — 3 added, 1 removed · lines 92–96

````diff
@@ -92,4 +92,6 @@
 | REQ-711 | Replace the editor engine | P0 | TODO |
-| REQ-712 | *(free)* | — | — |
+| REQ-712 | Render Mermaid diagrams inline | P2 | DRAFT |
````

**Instruction:** Implement REQ-712 behind the editor adapter. Write the test first.
`````

The working directory and the file path are both stated, because an agent's working
directory is often not the file's repository. The instruction comes last, closest to the
agent's attention. The whole payload is shown on screen before it is copied.

---

## Local by construction

There is no mechanism by which MDWatch could send anything anywhere.

- **No network calls.** Every asset, editor, styles and scripts, loads from inside the app
  bundle. There is no CDN reference to remove.
- **No account, no API key.** It holds no secrets because it has nothing to authenticate to.
- **No telemetry.** The bundled editor's usage reporting is disabled explicitly.
- **Plain Markdown on disk.** No vault, no database, no import step. Delete MDWatch and
  every file is exactly where it was.

The agent you paste into is a separate program with its own network access. The clipboard
is the entire connection, which is why you can read every byte of it first.

---

## What it uses

Everything below is bundled inside the app. Nothing is fetched at runtime.

| Component | Purpose | Licence |
|---|---|---|
| [Toast UI Editor](https://github.com/nhn/tui.editor) 3.2.2 | The rendered editing surface | MIT |
| [DOMPurify](https://github.com/cure53/DOMPurify) 2.3.3 | Sanitises rendered HTML, vendored inside Toast UI | Apache-2.0 OR MPL-2.0 |
| [CodeMirror 6](https://codemirror.net) | The Markdown source view and its syntax colouring | MIT |
| [Lezer](https://lezer.codemirror.net) | Parsers behind CodeMirror's highlighting | MIT |
| Swift, AppKit, WebKit | The application shell | Apple platform frameworks |

The Swift side has **no third-party dependencies at all**. `Package.swift` declares five
local targets and nothing else.

Full notices in [`THIRD_PARTY_LICENSES.md`](THIRD_PARTY_LICENSES.md). Every licence above
permits redistribution inside a binary, and each requires its notice to travel with it,
which is what that file is for.

---

## What it isn't

- **Not a knowledge base.** No graph, no backlinks, no tags, no sync, no mobile app.
- **Not an IDE.** It never wraps, embeds or replaces your terminal.
- **Not an agent client.** It does not discover agents, list them, show their status or talk
  to them. It writes to your clipboard, and you decide where that goes.
- **Not finished.** A working prototype at 0.1.0. This file describes what runs today.

---

## Requirements

| | |
|---|---|
| Operating system | macOS 13 Ventura or later |
| Processor | Apple Silicon, M1 or newer. Intel is not supported. |
| Size | Under 5 MB. No installer, no background service. |

---

## Install

**1. Get the app.** Download the `.dmg` from
[Releases](../../releases/latest), open it, and drag MDWatch to your Applications folder.

**2. Clear the quarantine flag.** MDWatch has no Apple Developer certificate, so macOS
marks the download as quarantined and refuses the first launch. One command clears it:

```sh
xattr -dr com.apple.quarantine /Applications/MDWatch.app
```

That removes an attribute macOS adds to files that arrived from the internet. It grants the
app nothing. If you would rather not run a command against a binary you did not build,
[build it yourself](#build-from-source) instead, which is two commands.

**3. Open it.** MDWatch launches to an empty container list. Right-click in the sidebar to
make your first container, then drag files in from anywhere on disk, or use **+ Add File**.

### Opening Markdown files from Finder

MDWatch registers as a handler for `.md`, `.markdown`, `.mdown` and `.mkd`. It does not seize
them on install — it registers as an *alternate* handler, so it appears under **Open With**
and whatever you use today keeps working.

To make it the default, right-click any Markdown file → **Get Info** → *Open with* →
**MDWatch** → **Change All…**. macOS will ask you to confirm.

A file opened this way goes to the container that already holds it. If none does, MDWatch
makes a container named after the file's folder and shows the folder's other Markdown files
greyed beneath it: click one to preview it, press `+` to add it. The pin on a container's
header decides whether later files from that folder are added without asking. Settings has
the default for folders MDWatch has not seen.

Markdown files also get a document icon carrying the MDWatch mark, so they are recognisable
in Finder without reading extensions.

### Opening a file from anywhere

Press `⌘K`, or paste on the home screen, or use **File → Open from Clipboard** (`⇧⌘O`).
Whatever a path arrives wearing is accepted:

| You paste | MDWatch opens |
|---|---|
| `/Users/you/dev/x/PLAN.md` · `~/dev/x/PLAN.md` · `file:///…` | that file |
| `` `docs/PLAN.md:42` `` · `docs/PLAN.md#L42` | the file, at line 42 |
| `[the plan](docs/PLAN.md)` | the link's target |
| `hub/platform/plans/APP.md` | the file whose path ends that way, on this Mac or another machine |
| `STATUS.md` | the file with that name; a list to pick from if there are several |
| `/home/you/dev/x/A.md` · `server:/home/you/dev/x/A.md` | the same file as this Mac sees it |
| `https://gitlab.com/group/repo/-/blob/main/docs/A.md` | `repo/docs/A.md` on disk |

Only Markdown is ever opened this way. A link to anything else finds nothing.

From a terminal, `mdw <any of the above>` does the same (`install.sh` links it into
`~/.local/bin`). `mdw --new [folder]` makes a new file; `mdw --link <path>` prints the link.

**Other machines.** A file on any machine you can reach with ssh opens like a local one —
no mounted drive needed. When a pasted path is not found on this Mac, the message offers
**Look on Another Machine…**: paste whatever you use to connect (`ssh you@server`, with
`-p` or `-i` if you use them) and MDWatch tests it, saves the machine and opens the file.
From then on every pasted path is also looked for on your saved machines; if two have it,
you choose. `you@server:/path/file.md` pasted anywhere does both at once. **File → Other
Machines…** lists and removes them. Only how to connect is saved, never a password or a key,
and the machine must accept your login without asking.

**Nothing is polled.** A change to a file on this Mac is reported by macOS; a change on
another machine by that machine, over one ssh connection held while MDWatch is open
(Linux with `python3`; nothing is installed there). Anything else is looked at when MDWatch
comes to the front.

**For an agent.** To hand the user a file, print either of:

```
mdwatch://open?path=<url-encoded path>&line=<n>
mdw <path>:<n>
```

The path may be the agent's own view of the file; MDWatch translates it.

### New files

`⌘N` makes `Untitled.md` beside the file that is open (or in the notes folder from Settings)
and puts the cursor in it — no prompt. Once it starts with a heading, a save offers that
heading as the file's name.

### In Finder

| Where | What you get |
|---|---|
| Toolbar | An **MDWatch** button: *New Markdown File Here*, and *Open … in MDWatch* for selected Markdown files. Works in every folder, iCloud Drive included. |
| Right-click a Markdown file | **Open in MDWatch** |
| Right-click a folder, or the empty space in one | **New Markdown File in MDWatch** |
| Right-click a folder → Services | **New Markdown File in MDWatch** (works where the extension's items do not appear) |
| Select a path in any app → Services | **Open in MDWatch** |
| Double-click, Open With, drop on the Dock icon | the file opens |
| Dock menu, Apple menu → Recent Items | files opened lately |
| Space bar | macOS itself renders Markdown in Quick Look since version 27; MDWatch adds nothing there |

The toolbar button and the right-click items come from a Finder extension. If they are
missing, enable MDWatch under System Settings → General → Login Items & Extensions → Finder
Extensions. The extension watches your home folder and mounted drives, not the whole disk,
and creates nothing itself: it hands MDWatch a `mdwatch://` link.

### When files move

A row marked ⚠︎ is a file that is no longer where its container says — usually because a
folder was renamed or moved. **File → Find Moved Files** looks for each one by its name
within its folder's name, and re-points the row when exactly one such file exists. When
there are two it leaves the row alone and says so: choosing between copies is yours. **File
→ Remove Missing Files…** drops the rows that are left. Neither touches a file on disk.

### Seeing what an agent changed

MDWatch remembers what a file said each time you see it here (a few versions per file, kept in
`~/Library/Application Support/MDWatch/versions`, never beside your files).

- An agent rewrites the open file: the strip says `Reloaded: PLAN.md changed on disk. 3 added, 1 removed · lines 10–14.` with **Show Changes**.
- You open a file that changed since you last saw it, even days ago: the strip says so, with **Show Changes**.
- **View > Show Changes** (⇧⌘D) at any time: the document against the version before, added lines green, removed lines red, the changed words marked, unchanged stretches folded. Pick an older version from the menu at the top. Click a line to go to it. Esc closes.

Your own saves are never reported as someone else's change.

### Finding things

- **⌘F** finds in the open document, in either view; ⌘G and ⇧⌘G step through the matches.
- **⇧⌘F** (or ⌘K) searches inside every file in your containers and the greyed files beside them, on this Mac and on other machines. Return opens the file at that line.

### Links between files

A click on a link in the formatted view opens what it points at: another Markdown file (relative
to the file you are in, with `#heading` or `:line`), a heading in the same file, or a web page in
your browser. ⌥-click puts the cursor in the link instead. A path written as `code`, and any link
or path in the source view, opens with ⌘-click. **⌘[** and **⌘]** go back and forward through the
files you have shown (also in the Go menu).

### When an agent changes a file you are editing

Nothing is discarded and nothing is overwritten. A strip above the document says the file
changed on disk and offers **Show Diff**, **Take Theirs** and **Keep Mine**. A save that
finds the disk changed since the file was opened writes nothing and shows the same strip.

### First five minutes

| | |
|---|---|
| Open a file | `⌘K`, then paste a path or type part of a name |
| Start a file | `⌘N` |
| Make a container | Right-click the sidebar, or `⇧⌘N` |
| Add files | Drag them in from Finder, **+ Add File**, or `+` on a greyed row |
| Read a file | Click it. Markdown opens rendered, ready to edit |
| See the source | **MD** in the toolbar. It shows the file's own text, exactly |
| Save | `⌘S`. Nothing else writes to disk, and only the lines you changed are changed |
| Send to an agent | Select text, click **Send to Agent**, or `⇧⌘A` |
| Settings | `⌘,` for theme, autosave, text width, where opened files go, other machines |
| Spot an agent's edit | The name turns brand-coloured with a `↻` in the sidebar |

---|---|
| Make a container | Right-click the sidebar, or `⌘N` |
| Add files | Drag them in from Finder, or **+ Add File** |
| Read a file | Click it. Markdown opens rendered, ready to edit |
| See the source | **MD** in the toolbar |
| Save | `⌘S`. Nothing else writes to disk |
| Send to an agent | Select text, click **Send to Agent**, or `⇧⌘A` |
| Settings | `⌘,` for theme, autosave and text width |
| Spot an agent's edit | The name turns brand-coloured with a `↻` in the sidebar |

---

## Build from source

Requires Xcode command line tools and Node 20+.

```sh
# 1. Bundle the source editor (CodeMirror 6) into Resources/
cd web && npm install && npm run build && cd ..

# 2. Build the app bundle
./build.sh

# 3. Install it to /Applications and register it with macOS
./scripts/install.sh              # install
./scripts/install.sh --default    # install, and claim Markdown files

# 4. Run it
open /Applications/MDWatch.app
```

`install.sh` matters more than it looks. macOS registers **any** `.app` it finds on disk, so
a bundle left in `build/` becomes a second MDWatch in *Open With* — and since LaunchServices
does not prefer `/Applications`, that build copy can win the Markdown handler and then break
on your next build. Unregistering it does not stick; macOS re-scans and adds it back. So the
script installs and then **deletes `build/MDWatch.app`**. It is a build artefact; `build.sh`
recreates it in seconds.

**Rebuilding does not update `/Applications`** — run both, in order.

`build.sh` runs its gates before it compiles:

- **Module boundaries** — `MDCore` must not import AppKit, WebKit, `UserDefaults` or
  `DispatchSource`. A violating import fails the build, not a review.
- **No disk access above the platform layer** — the UI may not call `FileManager` or read a
  file itself. Everything goes through `FileSystemPort.run`, which runs off the main thread
  with a deadline. This is the fence behind "the window never freezes on a file".
- **No file over 500 lines.**
- **Contrast** — every text-on-surface pair is checked against WCAG AA in both themes.

Tests, all of them, with one command:

```sh
./scripts/check.sh          # --fast skips the corpus and the app scenarios
```

| Layer | What it runs | Proves |
|---|---|---|
| `swift test` | the core against plain inputs; the platform against real temp files and, when reachable, a real remote machine over ssh | the rules, and that files behave |
| `npm test` in `web/` | the merge that keeps a file's formatting, and the document state | a save changes only what was edited |
| `npm run test:page` | the shipped page in WebKit | what the user sees and what a save would write |
| `npm run test:corpus` | every Markdown file in your own containers, loaded and saved in the page; nothing is written | fidelity on real documents |
| `scripts/smoke/run.py` | the built app, launched with its own settings and a temp folder, driven without a mouse | launch, every way in, saving, conflicts, containers, new files |

The app scenarios read the app's event log (one JSON line per thing it does, on stderr and
in the unified log under `app.mdwatch.MDWatch`) and drive it through `mdwatch://automation/…`
links, which the app accepts only when started with `MDWATCH_AUTOMATION=1`.

To package a disk image from a build:

```sh
./scripts/make-dmg.sh
```

Tagging a version cuts a release automatically: `git tag v0.1.0 && git push --tags` builds
on an Apple Silicon runner, runs the tests, packages the `.dmg` and attaches it to a GitHub
Release with its checksum.

---

## How it is put together

```
MDCore        document rules, containers, ports, payload   no platform imports
MDPlatform    filesystem, watchers, preferences            Foundation only
MDBridge      WKWebView transport                          the host ↔ web contract
MDUI          AppKit views, menu, dialogs, clipboard
MDWatchApp    composition root, wiring only
web/          the document surface: editor, diff, source view
```

Dependencies point inward. `MDCore` depends on nothing above it, which is what makes it
testable against fakes and portable to another host later.

The editor surface in `Resources/index.html` is plain HTML and JavaScript, driven by the
Swift host over a small message bridge. Everything in `web/` is deliberately unaware of
the host it runs in.

---

## Licence and warranty

MIT. See [`LICENSE`](LICENSE).

**There is no warranty of any kind, and no liability.** The MIT licence states it in full,
and it is worth reading rather than skipping:

> THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED,
> INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR
> PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE
> FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
> OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
> DEALINGS IN THE SOFTWARE.

In plain terms: you run MDWatch at your own risk, and you are responsible for your own
files. It writes to disk only when you press `⌘S`, it never deletes a file, and removing a
file from a container leaves it untouched on disk. That is the design, not a promise. **Keep
backups of anything you cannot lose**, as you would with any editor.

This is a working prototype at 0.1.0, unsigned and not notarised. It is published in the
hope that it is useful. It is not a supported product, and no support is implied.

Bundled third-party components and their licences are listed in
[`THIRD_PARTY_LICENSES.md`](THIRD_PARTY_LICENSES.md).
