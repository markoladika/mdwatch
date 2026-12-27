"""S0/S1 — launch, and never blocking on a file."""
from harness import App, Workspace, check, real_library_layout, S20


def T1_1():
    """Launch is ready in under 1 s with the real library layout"""
    with App(containers=real_library_layout(), locations=[S20]) as app:
        ready = app.wait("launch.ready", timeout=60)
        check(ready["ms"] < 1000, f"launch.ready took {ready['ms']} ms")
        took = app.ping(timeout=1.0)
        return f"ready {ready['ms']} ms, ping {took*1000:.0f} ms"


def T1_2():
    """Launch stays under 1 s, and answers, with 5 files that block forever"""
    ws = Workspace()
    try:
        good = [ws.file(f"note{i}.md") for i in range(5)]
        stuck = [ws.fifo(f"stuck{i}.md") for i in range(5)]
        with App(containers=[{"name": "Mixed", "paths": good + stuck}]) as app:
            ready = app.wait("launch.ready", timeout=5)
            check(ready["ms"] < 1000, f"launch.ready took {ready['ms']} ms")
            app.send("automation/open", path=good[0])
            done = app.wait("open.done", lambda e: e["path"] == good[0], timeout=1.0)
            return f"ready {ready['ms']} ms"
    finally:
        ws.close()


def T1_3():
    """A file on a machine that does not answer: 'opening', then 'cannot open', app usable throughout"""
    ws = Workspace()
    try:
        good = ws.file("good.md")
        # 192.0.2.1 is reserved for documentation: a connection to it never completes.
        nowhere = {"name": "nowhere", "localRoot": ws.dir + "/far", "remoteRoot": "/srv", "sshHost": "192.0.2.1"}
        stuck = ws.dir + "/far/doc.md"
        with App(containers=[{"name": "Mixed", "paths": [good, stuck]}], locations=[nowhere]) as app:
            app.wait("launch.ready", timeout=5)
            app.send("automation/select", path=stuck)        # a click on its row in the sidebar
            app.wait("open.start", lambda e: e["path"] == stuck, 2)
            took = app.ping(timeout=0.5)
            state = app.until("'opening' shown", lambda s: s["banner"].startswith("progress: Opening"), timeout=3)
            failed = app.wait("open.failed", lambda e: e["path"] == stuck, timeout=8)
            state = app.until("'cannot open' shown", lambda s: s["banner"].startswith("error: Cannot open"), timeout=2)
            app.open(good, timeout=1.5)
            return f"ping while opening {took*1000:.0f} ms; failed after {failed['t']/1000:.1f}s: {failed['why'][:40]}"
    finally:
        ws.close()


def T1_4():
    """Main thread never stalls over 100 ms in 60 s with the real library being watched"""
    with App(containers=real_library_layout(), locations=[S20]) as app:
        app.wait("launch.ready", timeout=10)
        app.drain(3)
        app.state()                       # resets the stall measurement after launch
        app.drain(60)
        state = app.state()
        stalls = [(e["t"], e["ms"]) for e in app.events if e["e"] == "main.stall"]
        check(state["longestStallMs"] <= 100, f"longest stall {state['longestStallMs']} ms; stalls (at ms, for ms): {stalls}")
        return f"longest stall {state['longestStallMs']} ms; passes: " + ", ".join(
            f"{e['group']} {e['files']} files {e['ms']} ms" for e in app.events if e["e"] == "monitor.pass")


def T1_6():
    """Nothing is polled: this Mac's files and s20's files are both reported by change notices"""
    with App(containers=real_library_layout() + [{"name": "s20", "paths": ["/Volumes/dev/CLAUDE.md"]}], locations=[S20]) as app:
        app.wait("launch.ready", timeout=10)
        app.wait("watch.remote", lambda e: e.get("push") is True, timeout=15)
        app.send("automation/monitor", id="m")
        m = app.wait("automation.monitor", timeout=3)
        check(m["timers"] == 0, f"{m['timers']} timers")
        check("local" in m["push"] and "ssh:s20-raw" in m["push"], f"told about changes by: {m['push']} of {m['groups']}")
        return f"0 timers; change notices from {m['push']}"
