"""S4 — open anything: every form a path arrives in, on this Mac and on s20."""
import os, time, urllib.parse
from harness import App, Workspace, Server, S20, Failure, check


def _need_server():
    if not Server.reachable():
        raise Failure("s20-raw is not reachable; this scenario needs it")
    return Server()


def T4_2():
    """Every pasted form of a file on s20 opens that file"""
    server = _need_server()
    try:
        unique = f"UNIQ{os.getpid()}"
        server.sh(f"mkdir -p '{server.remote}/plans/deep'")
        server.write(f"plans/deep/{unique}.md", "# Unique\n\n" + "\n".join(f"line {i}" for i in range(3, 80)) + "\n")
        mac = server.path(f"plans/deep/{unique}.md")
        remote = f"{server.remote}/plans/deep/{unique}.md"
        tilde = "~/" + remote.split("/", 3)[3]
        forms = [
            mac,                                              # as this Mac names it
            remote,                                           # as s20 names it
            f"s20:{remote}",
            f"s20-raw:{tilde}",
            f"file://s20{remote}",
            f"`{remote}:42`",
            f"\"{mac}\"",
            f"{server.name}/plans/deep/{unique}.md",          # part of the path
            f"[the plan](plans/deep/{unique}.md#L7)",
            f"{unique}.md",                                   # only the name
            f"mdwatch://open?path={urllib.parse.quote(remote, safe='')}&line=9",
        ]
        with App(locations=[S20]) as app:
            app.wait("launch.ready", timeout=5)
            times = []
            for form in forms:
                app.send("automation/home")
                time.sleep(0.2)
                started = time.time()
                app.open(form, lands=mac, timeout=8)
                times.append(time.time() - started - 0.6)
            check(max(times) < 3.0, "slow forms: " + ", ".join(f"{f[:24]}… {t:.1f}s" for f, t in zip(forms, times) if t >= 3.0))
            return f"{len(forms)} forms, slowest {max(times):.1f}s"
    finally:
        server.close()


def T4_3():
    """Two files fit: both are offered and none is opened. Nothing fits: it says where it looked"""
    ws = Workspace()
    try:
        ws.file("one/README-X.md"); ws.file("two/README-X.md")
        tracked = ws.file("tracked/keep.md")
        with App(containers=[{"name": "T", "paths": [tracked, ws.dir + "/one/README-X.md", ws.dir + "/two/README-X.md"]}]) as app:
            app.wait("launch.ready", timeout=5)
            app.send("automation/open", path="README-X.md")
            chosen = app.wait("open.choose", timeout=6)
            check(chosen["count"] == 2, f"{chosen['count']} candidates")
            time.sleep(0.5)
            check(app.count("open.start") == 0, "a file was opened without being chosen")

            app.send("automation/open", path="no/such/FILE-ZZZ.md")
            missing = app.wait("open.notfound", timeout=6)
            check(any("Spotlight" in t for t in missing["tried"]), f"tried: {missing['tried']}")
            state = app.until("'no file found' shown", lambda s: s["banner"].startswith("error: No file found"), 3)
            return state["banner"][:70]
    finally:
        ws.close()


def T4_5():
    """A path with a line number opens at that line"""
    ws = Workspace()
    try:
        path = ws.file("long.md", "# Long\n\n" + "\n\n".join(f"Paragraph number {i} here." for i in range(1, 120)) + "\n")
        with App() as app:
            app.wait("launch.ready", timeout=5)
            app.send("automation/open", path=f"{path}:201")
            app.wait("open.done", lambda e: e["path"] == path, 6)
            line = app.wait("open.line", timeout=3)
            check(line["line"] == 201, f"went to line {line['line']}")
    finally:
        ws.close()


def T4_6():
    """Locations survive a relaunch, and a share this Mac has mounted becomes one by itself"""
    with App(locations=[S20]) as app:
        app.wait("launch.ready", timeout=5)
        check([l["name"] for l in app.library()["locations"]] == ["s20"], "location missing")
        suite = app.suite
        app.keep = True
    with App(suite=suite) as again:
        again.wait("launch.ready", timeout=5)
        location = again.library()["locations"][0]
        check(location["remoteRoot"] == "/home/marko/dev" and location["sshHost"] == "s20-raw", f"{location}")
    # with nothing configured, and a mount the app has seen: discovered
    with App(settings={"volumeSources": '{"/Volumes/dev":"//marko@100.64.0.20/dev|smbfs"}'}) as fresh:
        fresh.wait("launch.ready", timeout=5)
        found = fresh.wait("locations.discovered", timeout=20)
        location = fresh.library()["locations"][0]
        check(location["localRoot"] == "/Volumes/dev" and location["remoteRoot"] == "/home/marko/dev"
              and location["sshHost"] == "s20-raw", f"discovered wrongly: {location}")
        return f"discovered: {location['name']} via {location['sshHost']} -> {location['remoteRoot']}"


def T4_8():
    """A file name that exists only on s20, tracked nowhere, is found and opened in under 3 s"""
    server = _need_server()
    try:
        name = f"ONLYONS20-{os.getpid()}.md"
        server.write(name, "# Only on s20\n")
        with App(locations=[S20]) as app:
            app.wait("launch.ready", timeout=5)
            started = time.time()
            app.send("automation/open", path=name)
            app.wait("open.done", lambda e: e["path"] == server.path(name), 6)
            took = time.time() - started
            check(took < 3.0, f"took {took:.1f}s")
            return f"{took:.1f}s"
    finally:
        server.close()


def T4_10():
    """A machine that cannot be reached does not stop the other places from answering"""
    ws = Workspace()
    try:
        here = ws.file("here/LOCAL-ONLY.md")
        dead = {"name": "dead", "localRoot": ws.dir + "/far", "remoteRoot": "/srv", "sshHost": "192.0.2.1"}
        with App(containers=[{"name": "H", "paths": [here]}], locations=[dead]) as app:
            app.wait("launch.ready", timeout=5)
            started = time.time()
            app.open("LOCAL-ONLY.md", lands=here, timeout=9)
            took = time.time() - started - 0.6
            check(app.ping(0.5) < 0.5, "the app stopped answering")
            return f"found locally in {took:.1f}s with a dead machine configured"
    finally:
        ws.close()


def T4_4():
    """Looking on a machine that does not answer says so, keeps the app usable, and ends with a clear message"""
    ws = Workspace()
    try:
        dead = {"name": "dead", "localRoot": ws.dir + "/far", "remoteRoot": "/srv", "sshHost": "192.0.2.1"}
        with App(locations=[dead]) as app:
            app.wait("launch.ready", timeout=5)
            app.send("automation/open", path="dead:/srv/plans/NOT-REACHABLE.md")
            app.until("'looking' shown", lambda s: s["banner"].startswith("progress: Looking for NOT-REACHABLE.md"), 3)
            worst = max(app.ping(0.5) for _ in range(5))
            app.wait("open.notfound", timeout=10)
            app.until("the result is shown", lambda s: s["banner"].startswith("error: No file found"), 3)
            return f"slowest answer while looking {worst*1000:.0f} ms"
    finally:
        ws.close()
