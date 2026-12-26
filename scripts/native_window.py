#!/usr/bin/env python3
"""Uses an installed native app the way a person does, in a real window on a virtual screen. Runs inside the system the
app is installed in (scripts/e2e_native_app.sh starts it there), with the standard library alone.

Usage: native_window.py PROGRAM IDENTIFIER STEP...

  create TITLE   opens the app, writes a post in it and finds it in the list
  find TITLE     opens the app and finds the post
  noport         started without a test driver (which opens a port of its own), nothing of the app listens on the network
  copies N       N copies of the database were made before an update
  refused        the window says that the data is from a newer version, and leaves it as it is
"""
import json, os, pathlib, re, signal, sqlite3, subprocess, sys, time, urllib.error, urllib.request

PROGRAM, IDENTIFIER = sys.argv[1], sys.argv[2]
HOME = pathlib.Path(os.environ.get("HOME", "/root"))
DATA = HOME / ".local/share" / IDENTIFIER
PORT, DISPLAY = 9517, ":95"
ELEMENT = "element-6066-11e4-a52e-4f735466cecf"


def fail(message):
    sys.exit(f"FAILED: {message}")


def person_environment():
    """As a person starts it from a menu: none of the variables a developer has. A DATABASE_URL must not be followed."""
    runtime = pathlib.Path("/tmp/native-runtime")
    runtime.mkdir(mode=0o700, exist_ok=True)
    return {"HOME": str(HOME), "PATH": "/usr/local/bin:/usr/bin:/bin", "LANG": "C.UTF-8", "DISPLAY": DISPLAY, "GDK_BACKEND": "x11",
            "XDG_RUNTIME_DIR": str(runtime), "LIBGL_ALWAYS_SOFTWARE": "1", "WEBKIT_DISABLE_DMABUF_RENDERER": "1",
            "WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS": "1",  # a container does not allow the browser's own
            "DATABASE_URL": "sqlite3:///nowhere/other.db"}


class Window:
    def __enter__(self):
        env = {**person_environment(), "TAURI_AUTOMATION": "true", "TAURI_WEBVIEW_AUTOMATION": "true"}
        self.log = open("/tmp/native-window.log", "w")
        self.screen = subprocess.Popen(["Xvfb", DISPLAY, "-screen", "0", "1280x900x24"], stderr=subprocess.DEVNULL)
        time.sleep(1)
        self.driver = subprocess.Popen(["dbus-run-session", "WebKitWebDriver", f"--port={PORT}"], env=env, stdout=self.log,
                                       stderr=self.log, start_new_session=True)
        time.sleep(1)
        options = {"webkitgtk:browserOptions": {"binary": PROGRAM, "args": []}}
        self.session = self.call("POST", "/session", {"capabilities": {"alwaysMatch": options}}, base="")["sessionId"]
        return self

    def __exit__(self, *_):
        try:
            self.call("DELETE", "")
        except Exception:
            pass
        os.killpg(self.driver.pid, signal.SIGTERM)
        self.driver.wait()
        self.screen.terminate()
        self.screen.wait()
        ended()

    def call(self, method, path, body=None, base=None):
        base = f"/session/{self.session}" if base is None else base
        data = json.dumps(body or {}).encode() if method == "POST" else None
        request = urllib.request.Request(f"http://127.0.0.1:{PORT}{base}{path}", data, {"Content-Type": "application/json"}, method=method)
        opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
        try:
            return json.load(opener.open(request, timeout=40))["value"]
        except urllib.error.HTTPError as error:
            raise LookupError(error.read().decode()[:400]) from None

    def text(self):
        return self.call("POST", "/execute/sync", {"script": "return document.body.innerText", "args": []})

    def wait(self, what, test, seconds=20):
        end = time.time() + seconds
        while True:
            try:
                found = test()
                if found:
                    return found
            except LookupError:
                pass
            if time.time() > end:
                self.log.flush()
                log = "".join(open(path, errors="replace").read()[-2500:] for path in DATA.glob("**/*.log"))
                fail(f"{what}. The page says:\n{self.text()[:1500]}\n{open(self.log.name).read()[-1500:]}\n{log}")
            time.sleep(0.2)

    def element(self, xpath):
        return self.wait(f"nothing on the page is {xpath}", lambda: self.call("POST", "/element", {"using": "xpath", "value": xpath}))[ELEMENT]

    def click(self, xpath):
        self.call("POST", f"/element/{self.element(xpath)}/click")

    def type(self, xpath, text):
        self.call("POST", f"/element/{self.element(xpath)}/value", {"text": text})

    def visit(self, path):
        self.wait("the window did not open", lambda: self.call("GET", "/url").startswith("app://localhost"))
        self.call("POST", "/execute/sync", {"script": f"location.href = {json.dumps(path)}", "args": []})

    def shows(self, text):
        self.wait(f"'{text}' did not appear", lambda: text in self.text())


def servers():
    """The process ids of the app's server."""
    name = os.path.basename(PROGRAM) + "-server"
    found = []
    for entry in pathlib.Path("/proc").glob("[0-9]*"):
        try:
            if name in (entry / "cmdline").read_bytes().split(b"\0")[0].decode() and " Z " not in (entry / "stat").read_text():
                found.append(int(entry.name))
        except OSError:
            pass
    return found


def ended():
    """The server ends with its window."""
    for _ in range(50):
        if not servers():
            return
        time.sleep(0.1)
    fail("the server is still running after its window closed")


def noport():
    logs = lambda: "".join(path.read_text(errors="replace") for path in DATA.glob("**/*.log"))
    pages = lambda: logs().count("GET Path: / ")
    before = pages()
    screen = subprocess.Popen(["Xvfb", DISPLAY, "-screen", "0", "1280x900x24"], stderr=subprocess.DEVNULL)
    time.sleep(1)
    app = subprocess.Popen(["dbus-run-session", PROGRAM], env=person_environment(), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                           start_new_session=True)
    try:
        for _ in range(100):
            if pages() > before:
                break
            time.sleep(0.2)
        else:
            fail(f"the window did not ask for the page:\n{logs()[-2000:]}")
        check_sockets()
    finally:
        os.killpg(app.pid, signal.SIGTERM)
        app.wait()
        screen.terminate()
        screen.wait()
    ended()


def check_sockets():
    """No listening TCP socket belongs to one of the app's processes."""
    own = set()
    pids = servers() or fail("the app's server is not running")
    pids += [int(open(f"/proc/{pid}/stat").read().rsplit(")", 1)[1].split()[1]) for pid in pids]  # and the window
    for pid in pids:
        for link in pathlib.Path(f"/proc/{pid}/fd").iterdir():
            try:
                own.update(re.findall(r"socket:\[(\d+)\]", os.readlink(link)))
            except OSError:
                pass
    for table in ("/proc/net/tcp", "/proc/net/tcp6"):
        if not os.path.exists(table):  # a system without IPv6
            continue
        for line in open(table).read().splitlines()[1:]:
            fields = line.split()
            if fields[3] == "0A" and fields[9] in own:
                fail(f"the app listens on {fields[1]}")
    print("ok: no network port")


def create(title):
    with Window() as window:
        window.visit("/posts/new")
        window.type("//input[@name='title' or @id='title']", title)
        window.type("//*[@name='body' or @id='body']", "Written in the window")
        window.click("//form//button[@type='submit']")
        window.shows(title)
        window.visit("/posts")
        window.shows(title)
    if (DATA / "app.db").stat().st_mode & 0o077 and DATA.stat().st_mode & 0o077:
        fail("other people on this computer can read the database")
    print(f"ok: wrote '{title}'")


def find(title):
    with Window() as window:
        window.visit("/posts")
        window.shows(title)
    print(f"ok: found '{title}'")


def copies(number):
    found = sorted((DATA / "copies").glob("app-*.db"))
    if len(found) != int(number):
        fail(f"{len(found)} copies of the database, not {number}: {found}")
    for copy in found:
        if sqlite3.connect(copy).execute("SELECT count(*) FROM posts").fetchone()[0] < 1:
            fail(f"{copy} does not hold the posts")
    print(f"ok: {number} copies")


def refused():
    rows = lambda: sqlite3.connect(DATA / "app.db").execute("SELECT version FROM cql_schema_migrations ORDER BY version").fetchall()
    before = rows()
    with Window() as window:
        window.shows("newer version")
    if rows() != before:
        fail("the refused database was changed")
    print("ok: a database of a newer version is refused")


steps = {"create": (create, 1), "find": (find, 1), "noport": (noport, 0), "copies": (copies, 1), "refused": (refused, 0)}
arguments = sys.argv[3:]
while arguments:
    step, count = steps[arguments.pop(0)]
    step(*[arguments.pop(0) for _ in range(count)])
