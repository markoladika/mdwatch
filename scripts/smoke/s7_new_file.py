"""S7 — a new file is one action, with the cursor in the text."""
import os, time, urllib.parse
from harness import App, Workspace, check


def T7_1():
    """New File: a file appears beside the open one, in its container, open, with the cursor in it"""
    ws = Workspace()
    try:
        a = ws.file("work/A.md")
        with App(containers=[{"name": "Work", "paths": [a]}]) as app:
            app.wait("launch.ready", timeout=5)
            app.open(a)
            app.send("automation/new")
            made = app.wait("new.created", timeout=5)["path"]
            app.wait("open.done", lambda e: e["path"] == made, 5)
            check(made == ws.dir + "/work/Untitled.md" and os.path.exists(made), f"made {made}")
            check(app.container("Work")["paths"] == [a, made], "not tracked beside the file it was made from")
            state = app.until("cursor in the document", lambda s: s["focused"], 3)
            check(state["document"] == made and state["preview"] == "", "not open as a tracked document")

            app.send("automation/new")                      # again: the name is made unique
            second = app.wait("new.created", timeout=5)["path"]
            check(second == ws.dir + "/work/Untitled 2.md", f"second was {second}")
            return "Untitled.md, Untitled 2.md"
    finally:
        ws.close()


def T7_2():
    """New File with nothing open goes to the notes folder, which is created if needed"""
    ws = Workspace()
    try:
        notes = ws.dir + "/My Notes"
        with App(settings={"notesFolder": notes}) as app:
            app.wait("launch.ready", timeout=5)
            app.send("automation/new")
            made = app.wait("new.created", timeout=5)["path"]
            app.wait("open.done", lambda e: e["path"] == made, 5)
            check(made == notes + "/Untitled.md", f"made {made}")
            library = app.library()
            check(any(made in c["paths"] for c in library["containers"]), "not tracked")
    finally:
        ws.close()


def T7_3():
    """A new-file link makes the file in the folder it names; a folder that is not there is refused with a message"""
    ws = Workspace()
    try:
        os.makedirs(ws.dir + "/From Finder")
        with App() as app:
            app.wait("launch.ready", timeout=5)
            app.hand("mdwatch://new?dir=" + urllib.parse.quote(ws.dir + "/From Finder", safe=""))
            made = app.wait("new.created", timeout=5)["path"]
            check(made == ws.dir + "/From Finder/Untitled.md", f"made {made}")
            app.wait("open.done", lambda e: e["path"] == made, 5)

            app.hand("mdwatch://new?dir=" + urllib.parse.quote(ws.dir + "/nope", safe=""))
            app.wait("new.failed", timeout=5)
            check(not os.path.exists(ws.dir + "/nope"), "the folder was created")
            app.until("the reason is shown", lambda s: s["banner"].startswith("error: Could not create"), 3)
    finally:
        ws.close()


def T7_4():
    """The first heading is offered as the name; accepting renames the file and the container follows"""
    ws = Workspace()
    try:
        a = ws.file("work/A.md")
        with App(containers=[{"name": "Work", "paths": [a]}]) as app:
            app.wait("launch.ready", timeout=5)
            app.open(a)
            app.send("automation/new")
            made = app.wait("new.created", timeout=5)["path"]
            app.wait("open.done", lambda e: e["path"] == made, 5)
            time.sleep(0.6)
            app.send("automation/mode", mode="markdown")
            app.until("source view", lambda s: s["mode"] == "markdown", 3)
            app.type("# Sprint plan\n\nFirst line.\n")
            check(app.save() == "saved", "save failed")
            app.until("the name is offered", lambda s: "Sprint plan.md" in s["banner"], 3)

            app.send("automation/strip", action="rename")
            renamed = app.wait("new.renamed", timeout=5)["path"]
            check(renamed == ws.dir + "/work/Sprint plan.md", f"renamed to {renamed}")
            check(os.path.exists(renamed) and not os.path.exists(made), "the file did not move")
            app.wait("open.done", lambda e: e["path"] == renamed, 5)
            check(app.container("Work")["paths"] == [a, renamed], "the container did not follow the rename")
            check(ws.read(renamed).decode() == "# Sprint plan\n\nFirst line.\n", "the text changed")
            return "Untitled.md -> Sprint plan.md"
    finally:
        ws.close()
