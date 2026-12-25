"""Looking after the library: files that moved, and rows whose file is gone."""
import time
from harness import App, Server, S20, Failure, check


def T9_1():
    """A tracked folder is renamed on s20: Find Moved Files re-points the rows; two copies are not guessed between"""
    if not Server.reachable():
        raise Failure("s20-raw is not reachable; this scenario needs it")
    server = Server()
    try:
        tag = server.name[-6:]
        server.sh(f"mkdir -p '{server.remote}/old-{tag}/plans-{tag}' '{server.remote}/old-{tag}/twice-{tag}'")
        server.write(f"old-{tag}/plans-{tag}/APP.md", "# App\n")
        server.write(f"old-{tag}/plans-{tag}/PLAN.md", "# Plan\n")
        server.write(f"old-{tag}/twice-{tag}/DUP.md", "# Dup\n")
        app_md, plan_md, dup_md = (server.path(f"old-{tag}/plans-{tag}/APP.md"),
                                   server.path(f"old-{tag}/plans-{tag}/PLAN.md"),
                                   server.path(f"old-{tag}/twice-{tag}/DUP.md"))
        with App(containers=[{"name": "Plans", "paths": [app_md, plan_md, dup_md]}], locations=[S20]) as app:
            app.wait("launch.ready", timeout=5)
            app.open(app_md)
            # the folder is renamed, and one file now exists in two places
            server.sh(f"mv '{server.remote}/old-{tag}' '{server.remote}/new-{tag}' && "
                      f"mkdir -p '{server.remote}/copy-{tag}/twice-{tag}' && "
                      f"cp '{server.remote}/new-{tag}/twice-{tag}/DUP.md' '{server.remote}/copy-{tag}/twice-{tag}/DUP.md'")
            app.wait("library.changed", lambda e: e["missing"] == 3, timeout=8)

            app.send("automation/findMoved")
            done = app.wait("library.relocated", timeout=30)
            new_app, new_plan = (server.path(f"new-{tag}/plans-{tag}/APP.md"), server.path(f"new-{tag}/plans-{tag}/PLAN.md"))
            check(done["moved"] == {app_md: new_app, plan_md: new_plan}, f"moved: {done['moved']}")
            check(done["undecided"] == {dup_md: 2}, f"undecided: {done['undecided']}")
            check(app.container("Plans")["paths"] == [new_app, new_plan, dup_md], f"container: {app.container('Plans')['paths']}")
            app.wait("open.done", lambda e: e["path"] == new_app, 8)       # the open document followed its file
            state = app.until("the result is shown", lambda s: s["banner"].startswith("info: Found 2 of 3"), 3)

            app.send("automation/removeMissing")
            app.wait("library.removedMissing", lambda e: e["rows"] == 1, timeout=8)
            check(app.container("Plans")["paths"] == [new_app, new_plan], "the missing row was not removed")
            check("DUP.md" in server.sh(f"ls '{server.remote}/new-{tag}/twice-{tag}'"), "a file was deleted")
            return state["banner"][6:90]
    finally:
        server.close()
