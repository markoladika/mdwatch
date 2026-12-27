"""S5 — every way in is the same way in."""
import os, subprocess, time, urllib.parse
from harness import App, Workspace, BUNDLE, check

MDW = os.path.join(BUNDLE, "Contents", "Resources", "mdw")
ROUTE = ["open.route", "open.resolved", "open.placed", "open.start", "open.done"]


def _route(app, path, trigger, timeout=8):
    """Runs `trigger`, then returns the open events it caused, in order."""
    app.send("automation/home")
    time.sleep(0.3)
    mark = len(app.events)
    trigger()
    app.wait("open.done", lambda e: e["path"] == path, timeout)
    return [e["e"] for e in app.events[mark:] if e["e"] in ROUTE], next(
        e["source"] for e in app.events[mark:] if e["e"] == "open.route")


def T5_1():
    """A Finder open, a clicked link, the mdw command's link, a paste and a home row all take the same route"""
    ws = Workspace()
    try:
        path = ws.file("notes/Door Test.md")
        link = subprocess.run([MDW, "--link", path], capture_output=True, text=True, check=True).stdout.strip()
        check(link == "mdwatch://open?path=" + urllib.parse.quote(path, safe=""), f"mdw built: {link}")
        relative = subprocess.run([MDW, "--link", "Door Test.md:7"], capture_output=True, text=True, check=True,
                                  cwd=os.path.dirname(path)).stdout.strip()
        check(relative == "mdwatch://open?path=" + urllib.parse.quote(path + ":7", safe=""), f"mdw built: {relative}")

        clipboard = subprocess.run(["pbpaste"], capture_output=True).stdout
        with App() as app:
            app.wait("launch.ready", timeout=5)
            seen = {}
            seen["finder"] = _route(app, path, lambda: app.hand(path))
            seen["link"] = _route(app, path, lambda: app.hand(link))
            seen["mdw"] = _route(app, path, lambda: app.hand(relative))
            try:
                subprocess.run(["pbcopy"], input=f"`{path}`".encode(), check=True)
                seen["paste"] = _route(app, path, lambda: app.send("automation/clipboard"))
            finally:
                subprocess.run(["pbcopy"], input=clipboard)        # put the user's clipboard back
            seen["home"] = _route(app, path, lambda: app.send("automation/home", path=path))

            for door, (events, source) in seen.items():
                check(events == ROUTE, f"{door} took a different route: {events}")
            sources = {door: source for door, (_, source) in seen.items()}
            check(sources == {"finder": "finder", "link": "link", "mdw": "link", "paste": "paste", "home": "home"},
                  f"sources: {sources}")
            return "5 doors, one route"
    finally:
        ws.close()


def T5_2():
    """A link opens its file when the app is not running at all"""
    ws = Workspace()
    try:
        path = ws.file("Cold Start.md")
        link = "mdwatch://open?path=" + urllib.parse.quote(path + ":3", safe="")
        with App(cold=link) as app:
            app.wait("launch.ready", timeout=15)
            done = app.wait("open.done", lambda e: e["path"] == path, 8)
            app.wait("open.line", timeout=3)
            return f"opened {done['t']} ms after launch"
    finally:
        ws.close()


def T5_3():
    """An automation link is refused when the app was not started for automation"""
    ws = Workspace()
    try:
        path = ws.file("a.md")
        with App(cold=path, automation=False) as app:
            app.wait("launch.ready", timeout=15)
            app.wait("open.done", lambda e: e["path"] == path, 8)
            app.hand("mdwatch://automation/quit")
            app.hand("mdwatch://automation/type?text=INJECTED")
            app.wait("automation.refused", timeout=5)
            time.sleep(1.0)
            check(subprocess.run(["pgrep", "-f", os.path.join(BUNDLE, "Contents", "MacOS")],
                                 capture_output=True).returncode == 0, "the app quit on an automation link")
            check(ws.read(path) == b"# Title\n\nBody.\n", "the file changed")
    finally:
        ws.close()


def T5_4():
    """A link to a file that is not Markdown, or that climbs out with .., opens nothing and writes nothing"""
    ws = Workspace()
    try:
        path = ws.file("safe.md")
        secret = os.path.join(ws.dir, "secret.txt.bak")
        with open(secret, "w") as f:
            f.write("not markdown")
        before = os.stat("/etc/hosts").st_mtime_ns
        with App() as app:
            app.wait("launch.ready", timeout=5)
            for target in ["/etc/hosts", ws.dir + "/../../../../etc/hosts", secret, "~/.ssh/config", "~/.zshrc"]:
                app.hand("mdwatch://open?path=" + urllib.parse.quote(target, safe=""))
                app.wait("open.notfound", timeout=6)
            check(app.count("open.start") == 0, "something was opened")
            check(os.stat("/etc/hosts").st_mtime_ns == before, "/etc/hosts was touched")
            app.hand("mdwatch://delete?path=" + urllib.parse.quote(path, safe=""))
            app.wait("open.refused", timeout=4)
            check(os.path.exists(path), "a file was removed by a link")
            return "5 refused, nothing opened"
    finally:
        ws.close()


def T5_2b():
    """Started by a link, the app opens the link's file - not last time's file first"""
    ws = Workspace()
    try:
        last = ws.file("last/Last Time.md")
        wanted = ws.file("now/Wanted.md")
        with App(containers=[{"name": "L", "paths": [last]}], settings={"lastSelected": last}) as seed:
            seed.wait("launch.ready", timeout=5)
            suite = seed.suite
            seed.keep = True
        with App(suite=suite, cold="mdwatch://open?path=" + urllib.parse.quote(wanted, safe="")) as app:
            app.wait("launch.ready", timeout=15)
            app.wait("open.done", lambda e: e["path"] == wanted, 8)
            time.sleep(0.6)
            started = [e["path"] for e in app.events if e["e"] == "open.start"]
            check(started == [wanted], f"opened: {started}")
        subprocess.run(["defaults", "delete", suite], capture_output=True)
    finally:
        ws.close()


def T5_5():
    """Files dropped on the window open through the same route; the last one dropped is the one shown"""
    ws = Workspace()
    try:
        a = ws.file("drop/A.md"); b = ws.file("drop/B.md")
        with App() as app:
            app.wait("launch.ready", timeout=5)
            app.send("automation/drop", paths=a + "\n" + b)
            app.wait("open.done", lambda e: e["path"] == b, 6)
            sources = [e["source"] for e in app.events if e["e"] == "open.route"]
            check(sources == ["drop", "drop"], f"sources: {sources}")
            library = app.library()["containers"]
            check(len(library) == 1 and library[0]["paths"] == [a, b], f"library: {library}")
    finally:
        ws.close()
