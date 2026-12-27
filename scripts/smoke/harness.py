"""Drives the built app without a mouse, and reads what it did from its event log.

The app is launched with an isolated settings suite, so a run never reads or changes
the real library. Commands go in on stdin as mdwatch:// URLs; events come back on
stderr as `@mdw {json}` lines.
"""
import json, os, queue, shutil, subprocess, tempfile, threading, time, urllib.parse, uuid

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
BUNDLE = os.path.join(ROOT, "build", "MDWatch.app")
BINARY = os.path.join(BUNDLE, "Contents", "MacOS", "MDWatch")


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
    def __init__(self, containers=None, settings=None, automation=True, env=None, locations=None,
                 suite=None, cold=None):
        # `suite`: reuse the settings a previous run left (a relaunch). `cold`: start the
        # app the way the system does, by handing it this file or link.
        self.suite = suite or ("app.mdwatch.smoke." + uuid.uuid4().hex[:10])
        self._fresh = suite is None
        self._cold = cold
        self.keep = False
        self.events = []
        self._queue = queue.Queue()
        self._containers = containers or []
        self._settings = settings or {}
        self._automation = automation
        self._env = env or {}
        self._locations = locations or []
        self.process = None

    # -- lifecycle

    def start(self):
        stored = [{"id": str(uuid.uuid4()).upper(), "name": c["name"], "paths": c["paths"],
                   "folders": c.get("folders", [])} for c in self._containers]
        if self._fresh:
            self._write("containers", json.dumps(stored))
        if self._locations:
            self._write("locations", json.dumps([
                dict({"id": str(uuid.uuid4()).upper(), "aliases": []}, **loc) for loc in self._locations]))
        for key, value in self._settings.items():
            self._write(key, value)
        env = dict(os.environ, MDWATCH_DEFAULTS_SUITE=self.suite, **self._env)
        # In the background unless asked otherwise: the test app never comes to the front
        # and never takes the keyboard, so the Mac stays usable while the scenarios run.
        if os.environ.get("MDWATCH_FOREGROUND") != "1":
            env["MDWATCH_BACKGROUND"] = "1"
        if self._automation:
            env["MDWATCH_AUTOMATION"] = "1"
        self.started = time.time()
        if self._cold:
            return self._start_cold(env)
        self.process = subprocess.Popen([BINARY], stdin=subprocess.PIPE, stderr=subprocess.PIPE,
                                        stdout=subprocess.DEVNULL, env=env, text=True)
        threading.Thread(target=self._pump, args=(self.process.stderr,), daemon=True).start()
        return self

    def _start_cold(self, env):
        """Launch Services starts the app and hands it `cold`; its log goes to a file."""
        self._log = tempfile.NamedTemporaryFile(prefix="mdw-smoke-", suffix=".log", delete=False).name
        command = ["open", "-g", "-n", "-a", BUNDLE, "--stderr", self._log]
        for key in ("MDWATCH_DEFAULTS_SUITE", "MDWATCH_AUTOMATION", "MDWATCH_BACKGROUND"):
            if key in env:
                command += ["--env", f"{key}={env[key]}"]
        subprocess.run(command + [self._cold], check=True)
        self.process = None

        def tail():
            with open(self._log) as log:
                while True:
                    line = log.readline()
                    if not line:
                        time.sleep(0.05)
                        continue
                    yield line
        threading.Thread(target=self._pump, args=(tail(),), daemon=True).start()
        return self

    def hand(self, target):
        """Hands the running app a file or a link, the way Finder or a click does."""
        subprocess.run(["open", "-g", "-a", BUNDLE, target], check=True)

    def _write(self, key, value):
        subprocess.run(["defaults", "write", self.suite, key, "-string", value], check=True)

    def _pump(self, lines):
        for line in lines:
            if line.startswith("@mdw "):
                try:
                    self._queue.put(json.loads(line[5:]))
                except ValueError:
                    pass

    def stop(self):
        if self.process and self.process.poll() is None:
            self.process.kill()
            self.process.wait()
        if self._cold:
            subprocess.run(["pkill", "-f", f"{BINARY}"], capture_output=True)
            if os.path.exists(self._log):
                os.remove(self._log)
        if self.keep:
            return
        forget(self.suite)

    def __enter__(self):
        return self.start()

    def __exit__(self, *exc):
        self.stop()

    # -- talking to it

    def send(self, _target, **query):
        url = "mdwatch://" + _target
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


    def until(self, what, condition, timeout=5.0, every=0.2):
        """Polls the app's state until `condition(state)` holds; returns that state."""
        deadline = time.time() + timeout
        while True:
            state = self.state()
            if condition(state):
                return state
            if time.time() > deadline:
                shown = {k: v for k, v in state.items() if k not in ("markdown", "_seen")}
                raise Failure(f"{what} not reached within {timeout}s (state: {shown})")
            time.sleep(every)

    def library(self, timeout=3.0):
        """Containers, their greyed neighbours, the preview, the locations."""
        token = uuid.uuid4().hex[:8]
        self.send("automation/library", id=token)
        return self.wait("automation.library", lambda e: e.get("id") == token, timeout)

    def container(self, name):
        return next((c for c in self.library()["containers"] if c["name"] == name), None)

    def open(self, text, timeout=8.0, lands=None):
        """Opens whatever `text` means, through the app's one open route. `lands` is the
        file it should end up showing, when that is not `text` itself."""
        path = lands or text
        self.send("automation/open", path=text)
        done = self.wait("open.done", lambda e: e["path"] == path, timeout)
        time.sleep(0.6)      # the editor settles for a moment after a load
        return done

    def type(self, text):
        self.send("automation/type", text=text)
        return self.until("dirty after typing", lambda s: s["dirty"], timeout=4)

    def save(self, timeout=8.0):
        token = uuid.uuid4().hex[:8]
        self.send("automation/save", id=token)
        return self.wait("automation.saved", lambda e: e.get("id") == token, timeout)["outcome"]


def forget(suite):
    """Removes everything a run kept under its suite: its settings and its file versions."""
    subprocess.run(["defaults", "delete", suite], capture_output=True)
    plist = os.path.expanduser(f"~/Library/Preferences/{suite}.plist")
    if os.path.exists(plist):
        os.remove(plist)
    shutil.rmtree(os.path.join(tempfile.gettempdir(), suite + "-versions"), ignore_errors=True)


def _mount_source(point):
    """`user@address` of the share mounted at `point`, read from this Mac — the test
    machine's address is not written into the repository."""
    for line in subprocess.run(["mount"], capture_output=True, text=True).stdout.splitlines():
        if f" on {point} (" in line and line.startswith("//"):
            return line[2:].split("/", 1)[0]
    return os.environ.get("MDWATCH_TEST_SERVER", "user@server.invalid")


S20_SOURCE = _mount_source("/Volumes/dev")
S20_ADDRESS = S20_SOURCE.split("@")[-1]
S20 = {"name": "s20", "localRoot": "/Volumes/dev", "remoteRoot": "/home/marko/dev",
       "mountURL": f"smb://{S20_SOURCE}/dev", "sshHost": "s20-raw"}


class Server:
    """Acts as an agent on s20: writes files there over ssh, in a folder of its own."""

    def __init__(self):
        self.name = f"mdwatch-test-{os.getpid()}-{uuid.uuid4().hex[:6]}"
        self.remote = f"/home/marko/dev/s20_shared/{self.name}"
        self.local = f"/Volumes/dev/s20_shared/{self.name}"
        self.sh(f"mkdir -p '{self.remote}'")

    @staticmethod
    def reachable():
        return subprocess.run(["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=6", "s20-raw", "true"],
                              capture_output=True).returncode == 0

    def sh(self, command):
        out = subprocess.run(["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=8", "-o", "ControlMaster=auto",
                              "-o", f"ControlPath={os.path.expanduser('~/Library/Caches/MDWatch')}/smoke-%C",
                              "-o", "ControlPersist=60", "s20-raw", command], capture_output=True, text=True)
        if out.returncode != 0:
            raise Failure(f"ssh failed: {out.stderr.strip()}")
        return out.stdout

    def path(self, name):
        """This Mac's name for a file in the test folder."""
        return f"{self.local}/{name}"

    def write(self, name, text):
        """In place, the way `>` does it."""
        self.sh(f"cat > '{self.remote}/{name}' <<'MDW_EOF'\n{text}MDW_EOF")

    def replace(self, name, text):
        """By rename, the way most editors save."""
        self.sh(f"cat > '{self.remote}/.tmp-{name}' <<'MDW_EOF'\n{text}MDW_EOF\nmv '{self.remote}/.tmp-{name}' '{self.remote}/{name}'")

    def read(self, name):
        return self.sh(f"cat '{self.remote}/{name}'")

    def delete(self, name):
        self.sh(f"rm -f '{self.remote}/{name}'")

    def listing(self):
        return self.sh(f"ls -A '{self.remote}'").split()

    def close(self):
        self.sh(f"rm -rf '{self.remote}'")


def real_library_layout():
    """The paths of the real containers — read only, to reproduce the real load."""
    out = subprocess.run(["defaults", "read", "app.mdwatch.MDWatch", "containers"],
                         capture_output=True, text=True)
    try:
        return [{"name": c["name"], "paths": c["paths"]} for c in json.loads(out.stdout)]
    except ValueError:
        return []
