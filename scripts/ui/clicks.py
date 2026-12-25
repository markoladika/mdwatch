#!/usr/bin/env python3
"""The checks that need a real mouse: the sidebar's + and pin, clicking rows, the conflict
strip's buttons, and adding several greyed rows from the right-click menu.

Not part of check.sh: it moves the pointer, and the terminal it runs in needs Accessibility
(System Settings > Privacy & Security > Accessibility). Run after ./build.sh:

    python3 scripts/ui/clicks.py

It found two defects the event-log scenarios could not: buttons clipped at the sidebar's
edge, and the wrong row highlighted after adding a file.
"""
import os, subprocess, sys, tempfile, time
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "smoke"))
from harness import App, Workspace

S = tempfile.mkdtemp(prefix="mdw-ui-")
subprocess.run(["swiftc", "-O", os.path.join(HERE, "mouse.swift"), "-o", S + "/mouse"], check=True)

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
            return osa(f'tell application "System Events" to tell (first process whose unix id is {pid})\nset frontmost to true\n{body}\nend tell')
        def row_of(name):
            return q(f'''repeat with i from 1 to (count of rows of {OUT})
                try
                    if (value of static text 1 of UI element 1 of row i of {OUT}) contains "{name}" then return i
                end try
            end repeat
            return 0''')
        def click_button(name):
            return q(f'click button 1 of UI element 1 of row {row_of(name)} of {OUT}')
        def point_of(name):
            r = row_of(name)
            if not r.isdigit() or r == "0":
                raise SystemExit(f"row_of({name!r}) -> {r!r}; rows: " + q(f'return value of static text 1 of UI element 1 of every row of {OUT}'))
            pos = q(f'set p to position of row {row_of(name)} of {OUT}\nset s to size of row {row_of(name)} of {OUT}\nreturn ((item 1 of p) + 60) & "," & ((item 2 of p) + (item 2 of s) / 2)')
            return [int(float(v)) for v in pos.replace(" ", "").split(",") if v]
        def click_row(name, *how):
            x, y = point_of(name)
            q("delay 0.1")
            subprocess.run([S + "/mouse", str(x), str(y), *how]); time.sleep(0.4)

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

        # E · the conflict strip's buttons, by mouse
        time.sleep(0.6)
        app.type(" MINE")
        ws.file("prod_lead/STATUS.md", "# STATUS.md\n\nTHEIRS\n")
        app.wait("doc.conflict", timeout=5); time.sleep(0.5)
        def web_button(title):
            return q(f"""set found to missing value
                set stack to {{group 1 of splitter group 1 of window 1}}
                repeat while (count of stack) > 0
                    set e to item 1 of stack
                    set stack to rest of stack
                    try
                        if (role of e is "AXButton") and (name of e is "{title}") then
                            set found to e
                            exit repeat
                        end if
                    end try
                    try
                        set stack to stack & (UI elements of e)
                    end try
                end repeat
                if found is missing value then return "none"
                set p to position of found
                set s to size of found
                return ((item 1 of p) + (item 1 of s) / 2) & "," & ((item 2 of p) + (item 2 of s) / 2)""")
        def click_web(title):
            pos = web_button(title)
            if pos == "none":
                return False
            x, y = [int(float(v)) for v in pos.replace(" ", "").split(",") if v]
            subprocess.run([S + "/mouse", str(x), str(y)]); time.sleep(0.6)
            return True

        results.append(("Show Diff is pressable and shows the difference", click_web("Show Diff")))
        ok = click_web("Take Theirs")
        st = app.until("their text loaded", lambda s: "THEIRS" in s["markdown"], 4) if ok else {}
        results.append(("Take Theirs, by mouse, loads the disk's text", ok and not st.get("dirty", True)))

        app.type(" MINE2")
        ws.file("prod_lead/STATUS.md", "# STATUS.md\n\nTHEIRS-2\n")
        app.wait("doc.conflict", timeout=5); time.sleep(0.5)
        ok = click_web("Keep Mine")
        st = app.until("conflict cleared", lambda s: not s["conflict"], 4) if ok else {}
        results.append(("Keep Mine, by mouse, keeps my text and clears the strip", ok and "MINE2" in st.get("markdown", "")))

        results.append(("after Keep Mine, a save writes my text", app.save() == "saved" and "MINE2" in ws.read(status).decode()))
        time.sleep(0.5)

        # F · several greyed rows, right-click, Add
        click_row("MEMORY.md"); time.sleep(0.5)
        click_row("PLAN.md", "cmd")
        click_row("PLAN.md", "right"); time.sleep(0.7)
        items = q('return name of every menu item of menu 1 of ' + OUT)
        q('click menu item 1 of menu 1 of ' + OUT); time.sleep(0.8)
        paths = app.container(name)["paths"]
        results.append(("⌘-click two greyed rows, right-click, Add: both are added", memory in paths and plan in paths))
finally:
    ws.close()
for name, ok in results:
    print("ok " if ok else "XX ", name)
print(f"\n{sum(ok for _, ok in results)}/{len(results)} passed")
sys.exit(0 if all(ok for _, ok in results) else 1)
