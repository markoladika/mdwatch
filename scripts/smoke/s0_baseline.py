"""S0/S1 — launch, and never blocking on a file."""
from harness import App, Workspace, check, real_library_layout


def T1_1():
    """Launch is ready in under 1 s with the real library layout"""
    with App(containers=real_library_layout()) as app:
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
