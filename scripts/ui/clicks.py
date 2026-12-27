#!/usr/bin/env python3
"""The checks made THROUGH THE WINDOW'S CONTROLS: the sidebar's + and pin, selecting rows, the
preview and tracked rows.

Each control is operated through macOS accessibility (press this button, select this row),
on a window that stays in the background. Nothing moves the pointer or types a key, so the
Mac stays usable while it runs. The terminal needs Accessibility (System Settings > Privacy &
Security). Run after ./build.sh:

    python3 scripts/ui/clicks.py

The one thing this cannot show is that a control is where a hand would find it — that is
what a look at the window is for (it found buttons clipped at the sidebar's edge).
"""
import os, subprocess, sys, tempfile, time
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "smoke"))
from harness import App, Workspace


def osa(script):
    r = subprocess.run(["osascript", "-e", script], capture_output=True, text=True)
    return (r.stdout + r.stderr).strip()

ws = Workspace()
results = []
try:
    status, agent, memory, plan = [ws.file(f"prod_lead/{n}", f"# {n}\n\nBody of {n}.\n") for n in ["STATUS.md", "AGENT.md", "MEMORY.md", "PLAN.md"]]
    with App(settings={"theme": "light"}) as app:
        app.wait("launch.ready", timeout=5)
        app.open(status); time.sleep(1.5)
        pid = app.process.pid
        OUT = "outline 1 of scroll area 1 of splitter group 1 of window 1"
        def q(body):
            return osa(f'tell application "System Events" to tell (first process whose unix id is {pid})\n{body}\nend tell')
        def row_of(name):
            return q(f'''repeat with i from 1 to (count of rows of {OUT})
                try
                    if (value of static text 1 of UI element 1 of row i of {OUT}) contains "{name}" then return i
                end try
            end repeat
            return 0''')
        def click_button(name):
            return q(f'click button 1 of UI element 1 of row {row_of(name)} of {OUT}')
        def row(name):
            r = row_of(name)
            if not r.isdigit() or r == "0":
                raise SystemExit(f"no row for {name!r}; rows: " + q(f'return value of static text 1 of UI element 1 of every row of {OUT}'))
            return f"row {r} of {OUT}"
        def click_row(name):
            # Selecting a row is what a click on it does.
            q(f'set selected of {row(name)} to true'); time.sleep(0.4)

        name = app.library()["containers"][0]["name"]
        print("rows:", q(f'return value of static text 1 of UI element 1 of every row of {OUT}'))

        # A · the + on a greyed row adds it
        click_button("AGENT.md"); time.sleep(0.8)
        ok = agent in app.container(name)["paths"]
        results.append(("+ on a greyed row adds the file", ok))

        # B · the pin switches "always open here" off, and on again
        before = app.container(name)["folders"]
        click_button(name.upper()); time.sleep(0.6)
        off = app.container(name)["folders"]
        results.append(("the pin switches 'always' off", before != [] and off == []))

        # C · with it off, clicking a greyed row previews without adding
        click_row("MEMORY.md")
        app.wait("open.done", lambda e: e["path"] == memory, 5)
        st = app.state()
        results.append(("clicking a greyed row previews it, adds nothing", st["preview"] == memory and memory not in app.container(name)["paths"]))

        click_button(name.upper()); time.sleep(0.6)
        results.append(("the pin switches 'always' on again", app.container(name)["folders"] != []))

        # D · clicking a tracked row opens it
        click_row("STATUS.md")
        app.wait("open.done", lambda e: e["path"] == status, 5)
        results.append(("clicking a tracked row opens it and ends the preview", app.state()["preview"] == ""))

        # Not here: the preview and tracked rows. They live in the web view, which does
        # not expose its controls to accessibility while its window is in the background.
        # A real click on each is made in WebKit by `npm run test:page` ("the status strip
        # shows, offers its actions, and reports a press"), and what each does is T2.4.
        # Not here: adding several greyed rows from the right-click menu. A context menu
        # opens where the pointer is, so it cannot be operated without one. It was checked
        # with a real mouse on 2026-12-25; the adding itself is covered by T6.3.
finally:
    ws.close()
for name, ok in results:
    print("ok " if ok else "XX ", name)
print(f"\n{sum(ok for _, ok in results)}/{len(results)} passed")
sys.exit(0 if all(ok for _, ok in results) else 1)
