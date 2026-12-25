"""Drives the built app without a mouse, and reads what it did from its event log.

The app is launched with an isolated settings suite, so a run never reads or changes
the real library. Commands go in on stdin as mdwatch:// URLs; events come back on
stderr as `@mdw {json}` lines.
"""
import json, os, queue, shutil, subprocess, tempfile, threading, time, urllib.parse, uuid

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
BINARY = os.path.join(ROOT, "build", "MDWatch.app", "Contents", "MacOS", "MDWatch")


class Failure(AssertionError):
    pass


def check(condition, message):
    if not condition:
        raise Failure(message)


class Workspace:
    """A temp folder of Markdown files, removed afterwards."""

    def __init__(self):
        self.dir = os.path.realpath(tempfile.mkdtemp(prefix="mdw-smoke-"))

    def file(self, name, text="# Title\n\nBody.\n"):
        path = os.path.join(self.dir, name)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as f:
            f.write(text)
        return path

    def fifo(self, name):
        """A file that blocks forever when opened or read, like a stale mount."""
        path = os.path.join(self.dir, name)
        os.mkfifo(path)
        return path

    def read(self, path):
        with open(path, "rb") as f:
            return f.read()

    def close(self):
        shutil.rmtree(self.dir, ignore_errors=True)


class App:
    def __init__(self, containers=None, settings=None, automation=True, env=None):
        self.suite = "app.mdwatch.smoke." + uuid.uuid4().hex[:10]
        self.events = []
        self._queue = queue.Queue()
        self._containers = containers or []
        self._settings = settings or {}
        self._automation = automation
        self._env = env or {}
        self.process = None

    # -- lifecycle

    def start(self):
        stored = [{"id": str(uuid.uuid4()).upper(), "name": c["name"], "paths": c["paths"]}
                  for c in self._containers]
        self._write("containers", json.dumps(stored))
        for key, value in self._settings.items():
            self._write(key, value)
        env = dict(os.environ, MDWATCH_DEFAULTS_SUITE=self.suite, **self._env)
        if self._automation:
            env["MDWATCH_AUTOMATION"] = "1"
        self.started = time.time()
        self.process = subprocess.Popen([BINARY], stdin=subprocess.PIPE, stderr=subprocess.PIPE,
                                        stdout=subprocess.DEVNULL, env=env, text=True)
        threading.Thread(target=self._pump, daemon=True).start()
        return self

    def _write(self, key, value):
        subprocess.run(["defaults", "write", self.suite, key, "-string", value], check=True)

    def _pump(self):
        for line in self.process.stderr:
            if line.startswith("@mdw "):
                try:
                    self._queue.put(json.loads(line[5:]))
                except ValueError:
                    pass

    def stop(self):
        if self.process and self.process.poll() is None:
            self.process.kill()
            self.process.wait()
        subprocess.run(["defaults", "delete", self.suite], capture_output=True)
        plist = os.path.expanduser(f"~/Library/Preferences/{self.suite}.plist")
        if os.path.exists(plist):
            os.remove(plist)

    def __enter__(self):
        return self.start()

    def __exit__(self, *exc):
        self.stop()

    # -- talking to it

    def send(self, action, **query):
        url = "mdwatch://" + action
        if query:
            url += "?" + urllib.parse.urlencode(query, quote_via=urllib.parse.quote)
        self.process.stdin.write(url + "\n")
        self.process.stdin.flush()

    def wait(self, name, where=None, timeout=5.0):
        """The next event called `name` (matching `where`), or a Failure at the deadline."""
        deadline = time.time() + timeout
        while True:
            for i, event in enumerate(self.events):
                if event.get("_seen"):
                    continue
                if event["e"] == name and (where is None or where(event)):
                    event["_seen"] = True
                    return event
            remaining = deadline - time.time()
            if remaining <= 0:
                recent = [e["e"] for e in self.events][-12:]
                raise Failure(f"no '{name}' within {timeout}s (recent events: {recent})")
            try:
                self.events.append(self._queue.get(timeout=min(remaining, 0.1)))
            except queue.Empty:
                pass

    def drain(self, seconds):
        end = time.time() + seconds
        while time.time() < end:
            try:
                self.events.append(self._queue.get(timeout=0.05))
            except queue.Empty:
                pass

    def count(self, name):
        self.drain(0)
        return sum(1 for e in self.events if e["e"] == name)

    def ping(self, timeout=1.0):
        """True when the main thread answers within `timeout`."""
        token = uuid.uuid4().hex[:8]
        sent = time.time()
        self.send("automation/ping", id=token)
        self.wait("automation.pong", lambda e: e.get("id") == token, timeout)
        return time.time() - sent

    def state(self, timeout=3.0):
        token = uuid.uuid4().hex[:8]
        self.send("automation/state", id=token)
        return self.wait("automation.state", lambda e: e.get("id") == token, timeout)

    def exited(self, timeout=5.0):
        try:
            self.process.wait(timeout)
            return True
        except subprocess.TimeoutExpired:
            return False


def real_library_layout():
    """The paths of the real containers — read only, to reproduce the real load."""
    out = subprocess.run(["defaults", "read", "app.mdwatch.MDWatch", "containers"],
                         capture_output=True, text=True)
    try:
        return [{"name": c["name"], "paths": c["paths"]} for c in json.loads(out.stdout)]
    except ValueError:
        return []
