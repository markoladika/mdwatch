"""S3 — a save changes only what you changed, in the real app."""
import os, time
from harness import App, Workspace, check

MESSY = """---
title: Messy
---

# Messy_document

<!-- v1 · a comment that runs
     over two lines -->

* star bullet with snake_case
* another

| a | b |
|---|--:|
| 1 |  2 |

Closing paragraph.
"""


def T3_3():
    """Autosave on: a file that is opened and left alone for 10 s is not written"""
    ws = Workspace()
    try:
        path = ws.file("messy.md", MESSY)
        before = (os.stat(path).st_mtime_ns, ws.read(path))
        with App(containers=[{"name": "Notes", "paths": [path]}], settings={"autosave": "on"}) as app:
            app.wait("launch.ready", timeout=5)
            app.open(path)
            app.drain(10)
            check(app.count("save.done") == 0 and not any(e["e"] == "automation.saved" for e in app.events), "a save happened")
            check((os.stat(path).st_mtime_ns, ws.read(path)) == before, "the file was written")
            state = app.state()
            check(state["mode"] == "preview" and not state["dirty"], f"not a clean formatted view: {state['mode']}")
            return "untouched after 10 s"
    finally:
        ws.close()


def T3_3b():
    """Autosave on: typing is written without being asked, and only the typed line changes"""
    ws = Workspace()
    try:
        path = ws.file("messy.md", MESSY)
        with App(containers=[{"name": "Notes", "paths": [path]}], settings={"autosave": "on"}) as app:
            app.wait("launch.ready", timeout=5)
            app.open(path)
            app.send("automation/type", text=" TYPED")
            app.wait("save.done", timeout=5)
            text = ws.read(path).decode()
            check(text == MESSY.replace("Closing paragraph.", "Closing paragraph. TYPED"), f"more than the typed line changed:\n{text}")
            return "one line changed"
    finally:
        ws.close()


def T3_1():
    """A document the engine reformats heavily is saved byte-identical when only one line is edited elsewhere"""
    ws = Workspace()
    try:
        path = ws.file("messy.md", MESSY)
        with App(containers=[{"name": "Notes", "paths": [path]}]) as app:
            app.wait("launch.ready", timeout=5)
            app.open(path)
            state = app.state()
            check(state["markdown"] == MESSY, "what would be saved with no edit is not the file's own text")
            app.type(" TYPED")
            check(app.save() == "saved", "save failed")
            check(ws.read(path).decode() == MESSY.replace("Closing paragraph.", "Closing paragraph. TYPED"), "more than one line changed")
            app.send("automation/mode", mode="markdown")
            state = app.until("source view", lambda s: s["mode"] == "markdown", 3)
            check(state["markdown"] == ws.read(path).decode() and not state["dirty"], "the source view differs from the file")
    finally:
        ws.close()
