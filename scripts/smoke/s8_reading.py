"""S8 — reading what agents write: what changed, find, search in files, links, back."""
import time
from harness import App, Workspace, Server, S20, Failure, check, forget

DOC = "# Plan\n\nStatus: draft.\n\nStep one.\n\nStep two.\n"


def T8_1():
    """An agent rewrites the open file: the strip says how much changed, and the change view shows it against the text from before"""
    ws = Workspace()
    try:
        a = ws.file("Plan.md", DOC)
        with App(containers=[{"name": "C", "paths": [a]}]) as app:
            app.wait("launch.ready", timeout=5)
            app.open(a)
            after = DOC.replace("Status: draft.", "Status: final.") + "\nStep three.\n"
            ws.file("Plan.md", after)
            app.wait("doc.reloaded", lambda e: e["path"] == a, 6)
            app.wait("doc.changed-since-seen", lambda e: e["origin"] == "disk", 4)
            state = app.until("the strip names the change", lambda s: s["banner"].startswith("info: Reloaded: Plan.md changed on disk."), 3)
            check("3 added, 1 removed" in state["banner"], f"strip: {state['banner']}")

            app.send("automation/strip", action="showChanges")
            app.wait("changes.shown", lambda e: e["base"] == "opened", 3)
            state = app.until("the change view is up", lambda s: s["changes"]["shown"], 3)
            check((state["changes"]["added"], state["changes"]["removed"]) == (3, 1), f"change view: {state['changes']}")
            check(state["banner"] == "", f"the strip stayed: {state['banner']}")
            check(not state["dirty"] and state["clean"], "looking at changes made the document unsaved")
            check(ws.read(a).decode() == after, "looking at changes wrote to the file")
            return state["changes"]["base"]
    finally:
        ws.close()


def T8_2():
    """A file that changed while the app was closed says so when it is opened again, and compares with what was seen last time"""
    ws = Workspace()
    suite = None
    try:
        a = ws.file("Notes.md", DOC)
        with App(containers=[{"name": "C", "paths": [a]}]) as first:
            first.wait("launch.ready", timeout=5)
            first.open(a)
            first.until("the first sight is recorded", lambda s: s["versions"] == ["opened"], 3)
            suite = first.suite
            first.keep = True
        ws.file("Notes.md", DOC + "\nAdded by an agent overnight.\n")
        with App(suite=suite) as app:
            app.keep = True
            app.wait("launch.ready", timeout=5)
            app.open(a)
            app.wait("doc.changed-since-seen", lambda e: e["origin"] == "opened", 4)
            state = app.until("the strip is shown", lambda s: "changed since you last saw it" in s["banner"], 3)
            check("2 added" in state["banner"], f"strip: {state['banner']}")
            check(state["versions"] == ["opened", "opened"], f"versions: {state['versions']}")

            # Opening it again with nothing changed says nothing.
            app.send("automation/home")
            time.sleep(0.4)
            seen = app.count("doc.changed-since-seen")
            app.open(a)
            time.sleep(0.6)
            check(app.count("doc.changed-since-seen") == seen, "an unchanged file was reported as changed")
            check(app.state()["banner"] == "", "a strip was shown for an unchanged file")
    finally:
        if suite:
            forget(suite)
        ws.close()


def T8_3():
    """The user's own saves are not reported as someone else's change; they are one version to compare with"""
    ws = Workspace()
    try:
        a = ws.file("Mine.md", DOC)
        with App(containers=[{"name": "C", "paths": [a]}]) as app:
            app.wait("launch.ready", timeout=5)
            app.open(a)
            for word in (" ONE", " TWO"):
                app.type(word)
                check(app.save() == "saved", "save failed")
                time.sleep(0.3)
            state = app.until("both saves are one version", lambda s: s["versions"] == ["you", "opened"], 3)
            check(app.count("doc.changed-since-seen") == 0, "my own save was reported as a change")
            app.send("automation/changes")
            state = app.until("the change view is up", lambda s: s["changes"]["shown"], 3)
            check(state["changes"]["added"] == 1 and state["changes"]["removed"] == 1, f"change view: {state['changes']}")
    finally:
        ws.close()


def T8_4():
    """A click on a link opens the file it names at its heading; Back and Forward walk the files shown; a dead link says so"""
    ws = Workspace()
    try:
        b = ws.file("docs/sub/B.md", "# B\n\n" + "filler\n\n" * 60 + "## Second part\n\nhere\n")
        a = ws.file("docs/A.md", "# A\n\nSee [B](sub/B.md#second-part) and [nothing](gone/Nope.md).\n")
        with App(containers=[{"name": "C", "paths": [a]}]) as app:
            app.wait("launch.ready", timeout=5)
            app.open(a)
            check(not app.state()["canGoBack"], "back is offered with one file shown")

            app.send("automation/clicklink", part="B.md")
            app.wait("link.followed", lambda e: e["as"] == "file", 3)
            app.wait("open.done", lambda e: e["path"] == b, 6)
            time.sleep(0.5)
            state = app.state()
            check(state["document"] == b and state["canGoBack"], f"after the link: {state['document']}")
            check(not state["dirty"], "following a link made a document unsaved")

            app.send("automation/back")
            app.wait("open.done", lambda e: e["path"] == a, 6)
            time.sleep(0.4)
            state = app.state()
            check(state["canGoForward"] and not state["canGoBack"], "history after back")
            app.send("automation/forward")
            app.wait("open.done", lambda e: e["path"] == b, 6)
            time.sleep(0.4)
            check(not app.state()["canGoForward"], "forward is still offered at the end")

            app.send("automation/back")
            app.wait("open.done", lambda e: e["path"] == a, 6)
            time.sleep(0.4)
            app.send("automation/clicklink", part="Nope.md")
            app.wait("open.notfound", timeout=8)
            state = app.until("the dead link is reported", lambda s: s["banner"].startswith("error: No file found"), 3)
            check(state["document"] == a, "a dead link left the document")
    finally:
        ws.close()


def T8_5():
    """Words are found inside tracked files and the greyed files beside them, with their lines"""
    ws = Workspace()
    try:
        a = ws.file("lib/A.md", "# A\n\nnothing here\n")
        b = ws.file("lib/B.md", "# B\n\nfirst\nThe Needle is on line four.\n")
        grey = ws.file("lib/Grey.md", "needle in a greyed file\n")
        ws.file("lib/skip.log", "needle in a log\n")
        with App(containers=[{"name": "lib", "paths": [a, b], "folders": [ws.dir + "/lib"]}]) as app:
            app.wait("launch.ready", timeout=5)
            app.open(a)
            deadline = time.time() + 5
            while grey not in app.container("lib")["neighbours"]:
                check(time.time() < deadline, "the greyed file never appeared")
                time.sleep(0.2)
            app.send("automation/search", id="s1", text="needle")
            hits = app.wait("automation.search", lambda e: e["id"] == "s1", 8)["hits"]
            found = sorted((h["path"], h["line"]) for h in hits)
            check(found == [(b, 4), (grey, 1)], f"hits: {hits}")
            app.send("automation/search", id="s2", text="ne")
            check(app.wait("automation.search", lambda e: e["id"] == "s2", 4)["hits"] == [], "two letters searched everything")
    finally:
        ws.close()


def T8_6():
    """Find in the document counts the matches in both views and changes nothing"""
    ws = Workspace()
    try:
        text = "# Find\n\nPolling is gone. No **polling** anywhere.\n\n- polling once more\n"
        a = ws.file("Find.md", text)
        with App(containers=[{"name": "C", "paths": [a]}]) as app:
            app.wait("launch.ready", timeout=5)
            app.open(a)
            app.send("automation/find", text="polling")
            state = app.until("matches are counted", lambda s: s["find"]["count"] == 3, 3)
            app.send("automation/mode", mode="markdown")
            time.sleep(0.4)
            state = app.until("matches are counted in the source", lambda s: s["mode"] == "markdown" and s["find"]["count"] == 3, 3)
            check(not state["dirty"] and state["clean"], "finding made the document unsaved")
            check(ws.read(a).decode() == text, "the file changed")
    finally:
        ws.close()


def T8_7r():
    """On s20: an agent's rewrite of the open file is offered as changes, and a word is found in files there with one call"""
    if not Server.reachable():
        raise Failure("s20-raw is not reachable; this scenario needs it")
    server = Server()
    try:
        server.write("Remote.md", "# Remote\n\nStatus: draft.\n")
        server.write("Other.md", "# Other\n\nthe haystack holds a needle\n")
        open_path, other = server.path("Remote.md"), server.path("Other.md")
        with App(containers=[{"name": "R", "paths": [open_path, other]}], locations=[S20]) as app:
            app.wait("launch.ready", timeout=5)
            app.open(open_path, timeout=12)
            app.drain(2)
            server.replace("Remote.md", "# Remote\n\nStatus: final.\n\nDone by the agent.\n")
            app.wait("doc.changed-since-seen", lambda e: e["origin"] == "disk", 10)
            app.send("automation/changes")
            state = app.until("the change view is up", lambda s: s["changes"]["shown"], 4)
            check((state["changes"]["added"], state["changes"]["removed"]) == (3, 1), f"change view: {state['changes']}")

            started = time.time()
            app.send("automation/search", id="r1", text="needle")
            hits = app.wait("automation.search", lambda e: e["id"] == "r1", 10)["hits"]
            check([(h["path"], h["line"]) for h in hits] == [(other, 3)], f"hits: {hits}")
            check(sorted(server.listing()) == ["Other.md", "Remote.md"], f"left on s20: {server.listing()}")
            return f"search over ssh in {time.time() - started:.1f}s"
    finally:
        server.close()
