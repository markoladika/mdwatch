"""S4 — open anything: every form a path arrives in, on this Mac and on s20."""
import os, time, urllib.parse
from harness import App, Workspace, Server, S20, S20_SOURCE, S20_ADDRESS, Failure, check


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
    with App(settings={"volumeSources": '{"/Volumes/dev":"//' + S20_SOURCE + '/dev|smbfs"}'}) as fresh:
        fresh.wait("launch.ready", timeout=5)
        found = fresh.wait("locations.discovered", timeout=20)
        location = fresh.library()["locations"][0]
        check(location["localRoot"] == "/Volumes/dev" and location["remoteRoot"] == "/home/marko/dev"
              and location["sshHost"] == "s20-raw", f"discovered wrongly: {location}")
        return f"discovered: {location['name']} via {location['sshHost']} -> {location['remoteRoot']}"


def T4_8():
    """A file name that exists only on s20, tracked nowhere, is found and opened; the next search is instant"""
    server = _need_server()
    try:
        first = f"ONLYONS20-{os.getpid()}.md"
        second = f"ALSOONS20-{os.getpid()}.md"
        server.write(first, "# Only on s20\n")
        server.write(second, "# Also only on s20\n")
        with App(locations=[S20]) as app:
            app.wait("launch.ready", timeout=5)
            # Cold: the app has just started and has to ask the machine what it holds.
            # How long that takes is the machine's doing — 1.5 s when s20 is idle, over
            # 3 s with a load average above 20 — so it is reported, and bounded by the
            # search's own deadline.
            started = time.time()
            app.send("automation/open", path=first)
            app.wait("open.resolved", lambda e: e["path"] == server.path(first), 8)
            cold = time.time() - started
            app.wait("open.done", lambda e: e["path"] == server.path(first), 8)
            # Warm: answered from the list the app now keeps. FINDING the file is what must
            # be fast; reading it afterwards is one more call to the machine, timed apart.
            app.send("automation/home")
            time.sleep(0.3)
            started = time.time()
            app.send("automation/open", path=second)
            app.wait("open.resolved", lambda e: e["path"] == server.path(second), 4)
            warm = time.time() - started
            app.wait("open.done", lambda e: e["path"] == server.path(second), 8)
            opened = time.time() - started
            # Spotlight is asked first and is given at most one second of its own.
            check(warm < 1.5, f"finding a file from the kept list took {warm:.1f}s")
            return f"found cold in {cold:.1f}s; then found in {warm:.2f}s, open after {opened:.1f}s"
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


def T4_11():
    """A machine with nothing mounted and nothing configured: `host:/path` opens over ssh, saves there, and its changes arrive"""
    server = _need_server()
    try:
        server.write("direct.md", "# Direct\n\nOn the server.\n")
        remote = f"{server.remote}/direct.md"
        local = "/ssh/s20-raw" + remote
        with App() as app:                                   # no locations at all
            app.wait("launch.ready", timeout=5)
            app.open(f"s20:{remote}", lands=local, timeout=15)   # `s20` cannot run commands; its sibling in ssh config can
            added = [e for e in app.events if e["e"] == "locations.added"]
            check(added and added[0]["ssh"] == "s20-raw", f"location added: {added}")
            check("On the server." in app.state()["markdown"], "the text did not arrive")

            app.type(" EDITED-HERE")
            check(app.save(timeout=15) == "saved", "save failed")
            check("EDITED-HERE" in server.read("direct.md"), "the save did not reach the server")

            time.sleep(1.0)
            server.replace("direct.md", "# Direct\n\nCHANGED BY AN AGENT.\n")
            app.wait("doc.reloaded", lambda e: e["path"] == local, timeout=8)
            check("CHANGED BY AN AGENT" in app.state()["markdown"], "the change did not arrive")

            app.send("automation/open", path="no-such-machine-zz:/tmp/a.md")
            missing = app.wait("open.notfound", timeout=15)
            check(any("No ssh access" in t for t in missing["tried"]), f"tried: {missing['tried']}")
            return "opened, saved, change pushed; unknown machine explained"
    finally:
        server.close()


def T4_12():
    """Not found: paste how you connect; the machine is saved, the file opens from it, and later pastes find files there by themselves"""
    server = _need_server()
    try:
        server.write("first.md", "# First\n")
        server.write("second.md", "# Second\n")
        first, second = f"{server.remote}/first.md", f"{server.remote}/second.md"
        with App() as app:                                           # no machines saved
            app.wait("launch.ready", timeout=5)
            app.send("automation/open", path=first)                  # a path as the server names it, no machine named
            app.wait("open.notfound", timeout=8)
            app.until("the button is offered", lambda s: s["banner"].startswith("error: No file found"), 3)

            app.send("automation/strip", action="machines")          # "Look on Another Machine…"
            time.sleep(0.5)
            app.send("automation/machines", paste="ssh " + S20_SOURCE)    # what the user has at hand
            app.wait("locations.added", timeout=15)
            app.wait("open.done", lambda e: e["path"].endswith("/first.md") and e["path"].startswith("/ssh/"), 12)

            # from now on nothing has to be said: the saved machine is looked on by itself
            app.send("automation/home")
            time.sleep(0.4)
            app.send("automation/open", path=second)
            done = app.wait("open.done", lambda e: e["path"].endswith("/second.md"), 12)
            machines = [l for l in app.library()["locations"] if l["sshHost"]]
            check(len(machines) == 1 and machines[0]["name"] == S20_ADDRESS, f"saved machines: {machines}")
            suite = app.suite
            app.keep = True
        with App(suite=suite) as again:                              # and it is still saved after a relaunch
            again.wait("launch.ready", timeout=5)
            again.open(first, lands=done["path"].replace("second.md", "first.md"), timeout=12)
            return "saved, opened, searched by itself, kept across a relaunch"
    finally:
        server.close()
