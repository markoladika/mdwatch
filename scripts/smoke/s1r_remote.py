"""S1 on the real s20: an agent's write reaches the app."""
import time
from harness import App, Server, S20, Failure, check


def T1_5r():
    """A file written on s20 - in place, replaced, deleted, recreated - is reported within 6 s, 10 runs"""
    if not Server.reachable():
        raise Failure("s20-raw is not reachable; this scenario needs it")
    server = Server()
    try:
        server.write("open.md", "# Open\n\nfirst\n")
        server.write("side.md", "# Side\n\nfirst\n")
        open_path, side_path = server.path("open.md"), server.path("side.md")
        with App(containers=[{"name": "Remote", "paths": [open_path, side_path]}], locations=[S20]) as app:
            app.wait("launch.ready", timeout=5)
            app.open(open_path)
            app.drain(3)                       # the first pass has learned what is there
            worst = 0.0

            def timed(action, name, where, timeout=6.0):
                nonlocal worst
                started = time.time()
                action()
                app.wait(name, where, timeout)
                worst = max(worst, time.time() - started)

            for run in range(10):
                # the file that is NOT open: flagged in the sidebar
                timed(lambda: server.write("side.md", f"# Side\n\nin place {run}\n"),
                      "library.changed", lambda e: side_path in e["changed"])
                # the file that IS open, with nothing unsaved: reloaded
                timed(lambda: server.replace("open.md", f"# Open\n\nreplaced {run}\n"),
                      "doc.reloaded", lambda e: e["path"] == open_path)
            state = app.state()
            check("replaced 9" in state["markdown"], "the open document shows the last server text")

            timed(lambda: server.delete("side.md"), "library.changed", lambda e: e["missing"] == 1)
            timed(lambda: server.write("side.md", "# Side\n\nback\n"),
                  "library.changed", lambda e: side_path in e["changed"] and e["missing"] == 0)
            return f"22 server-side changes, slowest seen after {worst:.1f}s"
    finally:
        server.close()
