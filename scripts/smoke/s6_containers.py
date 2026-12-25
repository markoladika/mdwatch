"""S6 — the right container, greyed neighbours, preview, and the always-open switch."""
import time
from harness import App, Workspace, check


def _folder(ws, name, files):
    return [ws.file(f"{name}/{f}") for f in files]


def T6_3():
    """Opening a file makes a container for its folder; the rest of the folder is greyed; preview adds nothing; add persists"""
    ws = Workspace()
    try:
        status, agent, memory, decisions = _folder(ws, "prod_lead", ["STATUS.md", "AGENT.md", "MEMORY.md", "DECISIONS.md"])
        ws.file("prod_lead/run.log", "not markdown")
        with App() as app:
            app.wait("launch.ready", timeout=5)

            # 1 · the first file from a folder nothing knows: a container named after it
            app.open(status)
            c = app.container("prod_lead")
            check(c and c["paths"] == [status], f"container after first open: {c}")
            check(c["folders"] == [ws.dir + "/prod_lead"], f"not bound to its folder: {c['folders']}")

            # 2 · the other Markdown beside it is greyed — and only Markdown
            c = _until(app, "prod_lead", lambda c: len(c["neighbours"]) == 3)
            check(c["neighbours"] == [agent, decisions, memory], f"neighbours: {c['neighbours']}")

            # 3 · switch "always" off; a greyed file now opens as a preview and is not added
            app.send("automation/bind", container="prod_lead", folder=ws.dir + "/prod_lead", on="false")
            time.sleep(0.3)
            app.open(memory)
            state = app.state()
            check(state["preview"] == memory, f"not a preview: {state['preview']!r}")
            check(app.container("prod_lead")["paths"] == [status], "a preview was added to the container")

            # 4 · add it: it is tracked, and no longer greyed
            app.send("automation/add", container="prod_lead", path=memory)
            c = _until(app, "prod_lead", lambda c: memory in c["paths"])
            check(memory not in c["neighbours"], "still greyed after being added")
            suite = app.suite
            app.keep = True

        # 5 · and it is still there after a relaunch
        with App(suite=suite) as again:
            again.wait("launch.ready", timeout=5)
            c = again.container("prod_lead")
            check(c["paths"] == [status, memory] and c["folders"] == [], f"after relaunch: {c}")
            return "container, 3 greyed, preview, add, relaunch"
    finally:
        ws.close()


def T6_4():
    """Always-open on: the next file from that folder lands in the container. Off: it is previewed"""
    ws = Workspace()
    try:
        a, b, c3 = _folder(ws, "plans", ["A.md", "B.md", "C.md"])
        other = ws.file("elsewhere/X.md")
        with App() as app:
            app.wait("launch.ready", timeout=5)
            app.open(a)                                         # makes "plans", bound
            name = app.library()["containers"][0]["name"]
            app.open(b)                                         # bound folder: added, no question
            check(app.container(name)["paths"] == [a, b], f"B was not added: {app.container(name)['paths']}")
            check(app.state()["preview"] == "", "B is shown as a preview")

            app.send("automation/bind", container=name, folder=ws.dir + "/plans", on="false")
            time.sleep(0.3)
            app.open(c3)                                        # not bound any more: preview, beside its neighbours
            check(app.container(name)["paths"] == [a, b], "C was added with the switch off")
            check(app.state()["preview"] == c3, "C is not a preview")

            app.open(other)                                     # another folder: its own container
            names = [c["name"] for c in app.library()["containers"]]
            check(names == [name, "elsewhere"], f"containers: {names}")
            check(app.state()["preview"] == "", "the preview did not end when another file opened")
            return f"containers {names}"
    finally:
        ws.close()


def T6_4b():
    """Settings decide what happens to a folder nothing knows: preview only, or the first container"""
    ws = Workspace()
    try:
        first = ws.file("first/keep.md")
        new = ws.file("fresh/NEW.md")
        with App(containers=[{"name": "First", "paths": [first]}], settings={"placement": "previewOnly"}) as app:
            app.wait("launch.ready", timeout=5)
            app.open(new)
            check(app.state()["preview"] == new, "not previewed")
            check([c["name"] for c in app.library()["containers"]] == ["First"], "a container was made")
        with App(containers=[{"name": "First", "paths": [first]}], settings={"placement": "firstContainer"}) as app:
            app.wait("launch.ready", timeout=5)
            app.open(new)
            check(app.container("First")["paths"] == [first, new], "not added to the first container")
    finally:
        ws.close()


def T6_5():
    """Opening a tracked file from a link selects it where it is and changes no container"""
    ws = Workspace()
    try:
        a = ws.file("x/A.md"); b = ws.file("y/B.md")
        with App(containers=[{"name": "Mine", "paths": [a, b]}]) as app:
            app.wait("launch.ready", timeout=5)
            app.open(b)
            library = app.library()
            check([c["name"] for c in library["containers"]] == ["Mine"] and library["containers"][0]["paths"] == [a, b],
                  f"the library changed: {library['containers']}")
    finally:
        ws.close()


def _until(app, name, condition, timeout=4.0):
    deadline = time.time() + timeout
    while True:
        c = app.container(name)
        if c and condition(c):
            return c
        if time.time() > deadline:
            raise AssertionError(f"container {name} never reached the expected state: {c}")
        time.sleep(0.2)
