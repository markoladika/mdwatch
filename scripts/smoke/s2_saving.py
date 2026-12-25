"""S2 — saving cannot lose work. Driven through the real app and its real web view."""
import os, stat, time
from harness import App, Workspace, Server, S20, Failure, check


def _app(ws, names=("a.md",), **kw):
    paths = [ws.file(n, f"# {n}\n\nOriginal.\n") for n in names]
    app = App(containers=[{"name": "Notes", "paths": paths}], **kw).start()
    app.wait("launch.ready", timeout=5)
    return app, paths


def T2_1():
    """Type, quit, answer Save: the text is on disk after the process has exited"""
    ws = Workspace()
    app, (a,) = _app(ws)
    try:
        app.open(a)
        app.type(" TYPED-BEFORE-QUIT")
        app.send("automation/answer", choice="save")
        app.send("automation/quit")
        check(app.exited(8), "the app did not quit")
        text = ws.read(a).decode()
        check("TYPED-BEFORE-QUIT" in text, f"the text is not on disk: {text!r}")
        return "saved, then exited"
    finally:
        app.stop(); ws.close()


def T2_1b():
    """Type, close the window, answer Save: saved, and the app quits without a second prompt"""
    ws = Workspace()
    app, (a,) = _app(ws)
    try:
        app.open(a)
        app.type(" TYPED-BEFORE-CLOSE")
        app.send("automation/answer", choice="save")
        app.send("automation/close")
        check(app.exited(8), "the app did not quit after its window closed")
        check("TYPED-BEFORE-CLOSE" in ws.read(a).decode(), "the text is not on disk")
    finally:
        app.stop(); ws.close()


def T2_1c():
    """Type, quit, answer Cancel: still running, still unsaved, nothing written"""
    ws = Workspace()
    app, (a,) = _app(ws)
    try:
        before = ws.read(a)
        app.open(a)
        app.type(" KEPT")
        app.send("automation/answer", choice="cancel")
        app.send("automation/quit")
        check(not app.exited(1.5), "the app quit although the prompt was cancelled")
        state = app.state()
        check(state["dirty"] and "KEPT" in state["markdown"], "the edit is gone")
        check(ws.read(a) == before, "something was written")
    finally:
        app.stop(); ws.close()


def T2_2():
    """Type, switch file, answer Save: the first file has the text, the second is untouched"""
    ws = Workspace()
    app, (a, b) = _app(ws, ("a.md", "b.md"))
    try:
        b_before = ws.read(b)
        app.open(a)
        app.type(" TYPED-IN-A")
        app.send("automation/answer", choice="save")
        app.open(b)
        check("TYPED-IN-A" in ws.read(a).decode(), "a.md does not have the text")
        check(ws.read(b) == b_before, "b.md was changed")
        state = app.state()
        check(state["document"] == b and not state["dirty"], f"not cleanly on b.md: {state['document']}")
    finally:
        app.stop(); ws.close()


def T2_3():
    """Disk changed by someone else before save: nothing written, both versions survive"""
    ws = Workspace()
    app, (a,) = _app(ws)
    try:
        app.open(a)
        app.type(" MINE")
        ws.file("a.md", "# a.md\n\nTHEIRS, written by another process.\n")
        outcome = app.save()
        check(outcome == "conflict", f"save outcome was {outcome}")
        check("THEIRS" in ws.read(a).decode() and "MINE" not in ws.read(a).decode(), "their text was overwritten")
        state = app.state()
        check(state["dirty"] and "MINE" in state["markdown"], "my text is gone from the editor")
        check(state["banner"].startswith("conflict:"), f"no conflict strip: {state['banner']!r}")
        check(not state["clean"], "the web layer believes it is saved")
        return state["banner"][:60]
    finally:
        app.stop(); ws.close()


def T2_4():
    """Disk changed while editing: edits kept, conflict shown; Take Theirs and Keep Mine both do what they say"""
    ws = Workspace()
    app, (a, b) = _app(ws, ("a.md", "b.md"))
    try:
        app.open(a)
        app.type(" MINE-A")
        ws.file("a.md", "# a.md\n\nTHEIRS-A\n")
        app.wait("doc.conflict", lambda e: e["path"] == a and e["reason"] == "whileEditing", timeout=4)
        state = app.state()
        check("MINE-A" in state["markdown"] and state["dirty"], "the edits were discarded")
        app.send("automation/strip", action="takeTheirs")
        state = app.until("their text loaded", lambda s: "THEIRS-A" in s["markdown"] and not s["dirty"], 3)
        check(state["banner"] == "" or state["banner"].startswith("info:"), f"strip still up: {state['banner']}")

        app.open(b)
        app.type(" MINE-B")
        ws.file("b.md", "# b.md\n\nTHEIRS-B\n")
        app.wait("doc.conflict", lambda e: e["path"] == b, timeout=4)
        app.send("automation/strip", action="keepMine")
        app.until("conflict cleared", lambda s: not s["conflict"], 3)
        check("THEIRS-B" in ws.read(b).decode(), "Keep Mine wrote before being asked to save")
        check(app.save() == "saved", "save after Keep Mine failed")
        check("MINE-B" in ws.read(b).decode(), "my text was not written")
    finally:
        app.stop(); ws.close()


def T2_5():
    """A write that fails leaves the document unsaved everywhere; saving again after the fix works"""
    ws = Workspace()
    app, (a,) = _app(ws)
    try:
        app.open(a)
        app.type(" AFTER-FAILURE")
        os.chmod(ws.dir, stat.S_IRUSR | stat.S_IXUSR)          # the folder refuses new files
        try:
            outcome = app.save()
            check(outcome.startswith("failed"), f"save outcome was {outcome}")
            state = app.state()
            check(state["dirty"], "the app believes it is saved")
            check(not state["clean"], "the web layer believes it is saved")
            check(state["banner"].startswith("error: Could not save"), f"no error strip: {state['banner']!r}")
        finally:
            os.chmod(ws.dir, stat.S_IRWXU)
        check(app.save() == "saved", "second save failed")
        check("AFTER-FAILURE" in ws.read(a).decode(), "the text is not on disk")
        state = app.until("clean after the second save", lambda s: not s["dirty"] and s["clean"], 3)
    finally:
        os.chmod(ws.dir, stat.S_IRWXU)
        app.stop(); ws.close()


def T2_6():
    """50 type-switch-save cycles across 5 files: every file ends with exactly its own text"""
    ws = Workspace()
    names = [f"f{i}.md" for i in range(5)]
    app, paths = _app(ws, names)
    try:
        expected = {p: [] for p in paths}
        for cycle in range(50):
            path = paths[cycle % 5]
            app.open(path)
            token = f" c{cycle:02d}x"
            app.type(token)
            expected[path].append(token.strip())
            app.send("automation/answer", choice="save")
        app.open(paths[0])                 # leaves the last one, saving it
        for path in paths:
            text = ws.read(path).decode()
            own = [t for t in expected[path] if t in text]
            foreign = [t for p, ts in expected.items() if p != path for t in ts if t in text]
            check(own == expected[path], f"{os.path.basename(path)} is missing {set(expected[path]) - set(own)}")
            check(not foreign, f"{os.path.basename(path)} holds another file's text: {foreign}")
        return "50 cycles"
    finally:
        app.stop(); ws.close()


def T2_3r():
    """On s20: a file changed on the server while I hold an edit is not overwritten by an immediate save"""
    if not Server.reachable():
        raise Failure("s20-raw is not reachable; this scenario needs it")
    server = Server()
    try:
        server.write("doc.md", "# Doc\n\nOriginal on the server.\n")
        path = server.path("doc.md")
        with App(containers=[{"name": "Remote", "paths": [path]}], locations=[S20]) as app:
            app.wait("launch.ready", timeout=5)
            for run in range(5):
                app.open(path) if run == 0 else None
                app.type(f" MINE{run}")
                theirs = f"# Doc\n\nAGENT WROTE THIS {run}\n"
                server.write("doc.md", theirs)          # in place, on the server
                outcome = app.save()                    # at once: inside the window the mount is stale in
                check(outcome == "conflict", f"run {run}: save outcome was {outcome}")
                check(server.read("doc.md") == theirs, f"run {run}: the agent's text was overwritten")
                app.send("automation/strip", action="takeTheirs")
                app.until("their text loaded", lambda s: f"AGENT WROTE THIS {run}" in s["markdown"] and not s["dirty"], 4)
                time.sleep(0.6)
            return "5 runs, the server's text intact each time"
    finally:
        server.close()


def T2_9():
    """On s20: 20 saves from the app leave only the file on the server - no side files"""
    if not Server.reachable():
        raise Failure("s20-raw is not reachable; this scenario needs it")
    server = Server()
    try:
        server.write("doc.md", "# Doc\n\nStart.\n")
        path = server.path("doc.md")
        with App(containers=[{"name": "Remote", "paths": [path]}], locations=[S20]) as app:
            app.wait("launch.ready", timeout=5)
            app.open(path)
            for i in range(20):
                app.type(f" s{i}")
                check(app.save() == "saved", f"save {i} failed")
            check(server.listing() == ["doc.md"], f"left behind: {server.listing()}")
            check("s19" in server.read("doc.md"), "the last save is not on the server")
            return "20 saves"
    finally:
        server.close()
