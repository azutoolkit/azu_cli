#!/usr/bin/env python3
"""Drives `azu connect` and `azu approve` from end to end: a real app in production mode, a private sshd, people with keys of
their own, both commands on a terminal, and (when Node has Playwright) the dashboard in a browser. First the short way, from a
machine that never saw the server to the dashboard, where nobody has to approve; then edit mode, with and without somebody who has to
sign; then the way with an approver.

Usage: python3 scripts/check_remote_dashboard.py BIN_AZU AZU_CHECKOUT
AZU_CHECKOUT is a clone of azutoolkit/azu with its shards installed. Needs OpenSSH's client, server and ssh-keygen. Changes
nothing in ~/.ssh. AZU_DASHBOARD_APP names an app compiled before; AZU_SCREENSHOT gets a picture of the dashboard.
"""
import getpass, json, os, pty, re, select, shlex, signal, socket, subprocess, sys, tempfile, time, urllib.error, urllib.parse, urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
azu, checkout = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])


def free_port():
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        return probe.getsockname()[1]


def wait_for(port, process, log):
    for _ in range(200):
        if process.poll() is not None:
            raise RuntimeError(Path(log).read_text())
        try:
            socket.create_connection(("127.0.0.1", port), timeout=0.1).close()
            return
        except OSError:
            time.sleep(0.05)
    raise RuntimeError(f"nothing listens on {port}")


class Terminal:
    """A command on a terminal of its own."""

    def __init__(self, root, *arguments, state=None):
        self.output = ""
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            os.chdir(root)
            os.execve(azu, [azu, *arguments], dict(os.environ, PATH=f"{root}:{os.environ['PATH']}", NO_COLOR="1", USER="ana", AZU_NO_UPDATE_CHECK="1",
                                                      XDG_STATE_HOME=f"{root}/{state or 'state-' + arguments[0]}", DISPLAY="", WAYLAND_DISPLAY="", WSL_DISTRO_NAME=""))

    def until(self, pattern, seconds=20):
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            if found := re.search(pattern, self.output):
                return found
            if select.select([self.fd], [], [], 0.1)[0]:
                try:
                    self.output += os.read(self.fd, 65536).decode(errors="replace").replace("\r", "")
                except OSError:
                    break
        raise AssertionError(f"{pattern!r} did not come: {self.output[-2000:]}")

    def type(self, text):
        os.write(self.fd, (text + "\n").encode())

    def interrupt(self):
        os.write(self.fd, b"\x03")

    def code(self, seconds=15):
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            done, status = os.waitpid(self.pid, os.WNOHANG)
            if done:
                self.pid = 0
                return os.waitstatus_to_exitcode(status)
            if select.select([self.fd], [], [], 0.05)[0]:
                try:
                    self.output += os.read(self.fd, 65536).decode(errors="replace")
                except OSError:
                    time.sleep(0.05)
        raise AssertionError(f"the command did not end: {self.output[-2000:]}")

    def stop(self):
        if self.pid:
            os.kill(self.pid, signal.SIGKILL)
            os.waitpid(self.pid, 0)


def fetch(url, data=None, **headers):
    # a browser knows that every name below localhost is this machine; the C library may not
    name = urllib.parse.urlsplit(url)
    if name.hostname.endswith(".localhost"):
        url, headers = url.replace(name.netloc, f"127.0.0.1:{name.port}", 1), {"Host": name.netloc, **headers}
    request = urllib.request.Request(url, data=data and data.encode(), headers={name.replace("_", "-"): value for name, value in headers.items()})
    try:
        with urllib.request.build_opener(urllib.request.ProxyHandler({})).open(request, timeout=30) as answer:
            return answer.status, answer.headers, answer.read().decode()
    except urllib.error.HTTPError as answer:
        return answer.code, answer.headers, answer.read().decode()


def ok(what):
    print(f"ok: {what}", flush=True)


with tempfile.TemporaryDirectory(prefix="azu-dash-") as directory:
    root = Path(directory)
    for name in ("host", "login", "ana", "sam", "eve"):
        subprocess.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", name, "-f", str(root / name)], check=True)

    binary = os.environ.get("AZU_DASHBOARD_APP") or str(root / "app")
    if not os.path.exists(binary):
        library = subprocess.run(["crystal", "env", "CRYSTAL_PATH"], capture_output=True, text=True, check=True).stdout.strip().split(":")[-1]
        subprocess.run(["crystal", "build", "--no-debug", "-o", binary, str(HERE / "remote_dashboard/app.cr")], check=True, cwd=checkout,
                       env=dict(os.environ, CRYSTAL_PATH=f"{checkout}/src:{checkout}/lib:{library}"))

    web, dashboard, ssh = free_port(), free_port(), free_port()
    url, audit = "https://ledger-production.example.com", root / "audit.log"
    app_log, ssh_log = root / "app.log", root / "sshd.log"

    def start_app(**settings):
        clean = {name: value for name, value in os.environ.items() if not name.startswith("REMOTE_DASHBOARD_")}
        process = subprocess.Popen([binary], cwd=directory, stdout=app_log.open("a"), stderr=subprocess.STDOUT,
                                   env=dict(clean, CRYSTAL_ENV="production", HOST="127.0.0.1", PORT=str(web), CSRF_SECRET="x" * 40, AUDIT=str(audit),
                                            REMOTE_DASHBOARD_URL=url, REMOTE_DASHBOARD_PORT=str(dashboard), **settings))
        wait_for(web, process, app_log)
        return process

    def end(process):
        process.terminate()
        process.wait(timeout=10)

    app = start_app()
    (root / "authorized_keys").write_text(f'restrict,port-forwarding,permitopen="127.0.0.1:{dashboard}" ' + (root / "login.pub").read_text())
    (root / "authorized_keys").chmod(0o600)
    (root / "sshd_config").write_text(f"""Port {ssh}
ListenAddress 127.0.0.1
HostKey {root}/host
PidFile {root}/sshd.pid
AuthorizedKeysFile {root}/authorized_keys
StrictModes no
UsePAM no
PasswordAuthentication no
KbdInteractiveAuthentication no
""")
    (root / "ssh_config").write_text(f"""Host production
  HostName 127.0.0.1
  Port {ssh}
  User {getpass.getuser()}
  IdentityFile {root}/login
  IdentitiesOnly yes
  UserKnownHostsFile {root}/known_hosts
  GlobalKnownHostsFile /dev/null
""")
    (root / "ssh").write_text(f'#!/bin/sh\nexec /usr/bin/ssh -F {shlex.quote(str(root / "ssh_config"))} "$@"\n')
    (root / "ssh").chmod(0o700)
    os.makedirs("/run/sshd", exist_ok=True)
    server = subprocess.Popen(["/usr/sbin/sshd", "-D", "-e", "-f", str(root / "sshd_config")], stdout=ssh_log.open("w"), stderr=subprocess.STDOUT)
    terminals = []

    def run(*arguments):
        terminals.append(Terminal(directory, *arguments))
        return terminals[-1]

    def connect(*more):
        return run("connect", "--dashboard", "--ssh", "production", "--remote-port", str(dashboard), "--as", "ana", "--key", str(root / "ana"),
                   "--reason", "Checkout answers 500", "--ticket", "OPS-7", *more)

    def approve(request, *more, key="sam", who="sam", answer="y"):
        command = run("approve", "--as", who, "--key", str(root / key), *more)
        command.until("Paste the request")
        command.type(request)
        command.until(r"\[y/N")
        command.type(answer)
        return command

    def short(*more, state="state-short"):
        terminals.append(Terminal(directory, "connect", "production", "--remote-port", str(dashboard), *more, state=state))
        return terminals[-1]

    def host_key(name):
        return f"[127.0.0.1]:{ssh} " + (root / f"{name}.pub").read_text()

    try:
        wait_for(ssh, server, ssh_log)

        # The short way: an app that only has the code for it, and a machine that never went there.
        first = short("--key", str(root / "ana"))
        first.until("authenticity of host")
        shown = subprocess.run(["ssh-keygen", "-l", "-f", str(root / "host.pub")], capture_output=True, text=True, check=True).stdout.split()[1]
        first.until(re.escape(shown))
        first.until("yes/no")
        first.type("no")
        assert first.code() == 1 and "REMOTE_DASHBOARD_PEOPLE" not in first.output, first.output
        first = short("--key", str(root / "ana"))
        first.until("yes/no")
        first.type("yes")
        setting = first.until(r'REMOTE_DASHBOARD_PEOPLE="([^"\n]+)"')[1]
        assert first.code() == 1 and setting.endswith(" ".join((root / "ana.pub").read_text().split()[:2])), first.output
        ok("azu connect asks about a new host with its fingerprint, and prints the one setting the app needs")

        end(app)
        app = start_app(REMOTE_DASHBOARD_PEOPLE=f'"{setting}"')
        wait_for(dashboard, app, app_log)
        fetch(f"http://127.0.0.1:{web}/boom/1")
        begun = time.monotonic()
        visit = short()
        visit.until("Why do you want to look")
        visit.type("Checkout answers 500")
        link = visit.until(r"Open (http://azu-[0-9a-f]+\.localhost:\d+/open/[\w-]+)")[1]
        took = time.monotonic() - begun
        assert "azu-request:" not in visit.output and "yes/no" not in visit.output, visit.output
        started = json.loads(audit.read_text().splitlines()[-1])
        name = setting.split()[0]
        assert (started["action"], started["person"], started["details"]["approver"], started["details"]["reason"]) == ("dashboard.session_start", name, name, "Checkout answers 500"), started
        browser = subprocess.run(["node", str(HERE / "remote_dashboard/browser.cjs"), link, f"http://127.0.0.1:{web}"], timeout=100)
        assert browser.returncode == 0, "the browser found something"
        visit.interrupt()
        visit.code()
        assert json.loads(audit.read_text().splitlines()[-1])["code"] == "left"
        ok(f"with that setting one command and a reason open the dashboard ({took:.1f} s)")

        named = short("--no-open", "--reason", "Again")
        named.until("Open http")
        named.interrupt()
        named.code()
        stranger = short("--key", str(root / "eve"), "--reason", "Curious", state="state-eve")
        stranger.until("; .* " + re.escape(" ".join((root / "eve.pub").read_text().split()[:2])))
        assert stranger.code() == 1 and "Open http" not in stranger.output, stranger.output
        ok("a key that is not on the list opens nothing, and its line is printed")

        known = (root / "known_hosts").read_text()
        (root / "known_hosts").write_text(host_key("eve"))
        moved = short("--reason", "Again")
        assert moved.code() == 1 and "HOST IDENTIFICATION HAS CHANGED" in moved.output and "yes/no" not in moved.output, moved.output
        (root / "known_hosts").write_text(known)
        ok("a host whose key has changed is refused, not asked about")

        # Edit mode: the browser asks, the terminal answers.
        closed = short("--edit", "--reason", "Ada is locked out")
        assert closed.code() == 2 and "REMOTE_DASHBOARD_EDIT" in closed.output, closed.output
        end(app)
        app = start_app(REMOTE_DASHBOARD_PEOPLE=f"{setting}; eve {(root / 'eve.pub').read_text().strip()}", REMOTE_DASHBOARD_EDIT="tasks,flags")
        wait_for(dashboard, app, app_log)
        events = lambda: [json.loads(line) for line in audit.read_text().splitlines()]
        visit = short("--edit", "--reason", "Ada is locked out")
        link = visit.until(r"Open (http://azu-[0-9a-f]+\.localhost:\d+/open/[\w-]+)")[1]
        assert "EDIT MODE for" in visit.output, visit.output
        rival = short("--edit", "--reason", "Me too", "--key", str(root / "eve"), state="state-eve")
        assert rival.code() == 1 and "Open http" not in rival.output, rival.output
        before = len(events())
        browser = subprocess.Popen(["node", str(HERE / "remote_dashboard/edit.cjs"), link, f"http://127.0.0.1:{web}"])
        time.sleep(1)
        if browser.poll() == 3:
            print("SKIP edit mode: playwright is not installed")
        else:
            def answer(shown, typed, after):
                visit.until(r"(?s)" + shown + r".*\[y/N\]: $", 40)
                time.sleep(1.5)  # a person reads, and the browser says that it waits
                assert len(events()) == expected, events()
                visit.type(typed)
                visit.until(after)
                visit.output = ""

            expected = before
            answer(r"PRODUCTION  .*users:unlock.*email +ada@example\.com", "y", r"Done\.\n  \| unlocked ada@example\.com\n")
            made = events()[before:]
            assert [(line["action"], line["details"]["kind"]) for line in made] == [("dashboard.change", "tasks"), ("dashboard.change_result", "tasks")], made
            assert made[0]["person"] == name and "ada@example.com" in made[0]["details"]["what"] and made[0]["details"]["reason"] == "Ada is locked out", made
            expected += 2
            answer(r"users:unlock", "n", r"Nothing was changed\.")
            answer(r"new_checkout", "y", r"Done\.")
            assert browser.wait(timeout=60) == 0, "the browser found something"
            assert len(events()) == expected + 2, events()
            assert "eve@example.com" not in visit.output + app_log.read_text(), "a page elsewhere asked for a change"
            ok("edit mode: a task and a flag changed after a yes, nothing after a no, and nothing for a page elsewhere")
        visit.interrupt()
        visit.code()

        # The way with an approver.
        end(app)
        app = start_app(ANA=str(root / "ana.pub"), SAM=str(root / "sam.pub"), REMOTE_DASHBOARD_ENABLED="true")
        wait_for(dashboard, app, app_log)
        fetch(f"http://127.0.0.1:{web}/boom/1")

        look = connect("--minutes", "30")
        request = look.until(r"azu-request:[\w\s-]+\.")[0]
        ok("azu connect goes through ssh and prints a request")

        refused = approve(request, answer="n")
        assert refused.code() == 1 and "azu-approval:" not in refused.output, refused.output
        own = run("approve", "--as", "sam", "--key", str(root / "ana"))
        own.until("Paste the request")
        own.type(request)
        assert own.code() == 1 and "your own request" in own.output, own.output
        ok("azu approve gives nothing for a no, or for one's own request")

        eve = approve(request, key="eve").until(r"azu-approval:[\w\s-]+\.[\w\s-]+\.")[0]
        blocked = connect()
        blocked.until("Paste the answer")
        blocked.type(eve)
        assert blocked.code() == 1 and "does not accept this approval" in blocked.output, blocked.output
        ok("the app refuses an approval by a key it does not list")

        given = approve(request, "--minutes", "20")
        shown = given.until(r"azu-approval:[\w\s-]+\.[\w\s-]+\.")
        for part in ("ana", "Checkout answers 500", "OPS-7", url, "SHA256:"):
            assert part in given.output, f"azu approve does not show {part}"
        approval = shown[0]
        # as a chat may give it back
        look.until("Paste the answer")
        look.type(f'> "{approval[:200]}')
        look.type(f'{approval[200:]}" there you go')
        link = look.until(r"Open (http://azu-[0-9a-f]+\.localhost:\d+/open/[\w-]+)")[1]
        base = link.split("/open/")[0]
        ok("the approval opens a relay")

        assert fetch(f"{base}/dev-dashboard")[0] == 403, "the relay answers without its secret"
        assert fetch(link, Host="attacker.example")[0] == 421, "the relay answers under another name"
        events = [json.loads(line) for line in audit.read_text().splitlines()]
        started = events[-1]
        assert (started["action"], started["person"], started["code"]) == ("dashboard.session_start", "ana", None), started
        assert started["details"]["approver"] == "sam" and started["details"]["reason"] == "Checkout answers 500", started
        ok("the session is in the audit log with who approved and why")

        browser = subprocess.run(["node", str(HERE / "remote_dashboard/browser.cjs"), link, f"http://127.0.0.1:{web}"], timeout=100)
        assert browser.returncode == 0, "the browser found something"
        assert fetch(link)[0] == 403, "the link worked twice"

        # A second connection with the same approval, as after a crash; the first one is replaced.
        again = connect("--approval", str(root / "approval"))
        assert again.code() != 0, "a missing file is no approval"
        (root / "approval").write_text(approval)
        again = connect("--approval", str(root / "approval"))
        again.until("Open http")
        ok("the same approval works again")

        back = run("approve", "--revoke", "--as", "sam", "--key", str(root / "sam"), "--ssh", "production", "--remote-port", str(dashboard), "--request", str(root / "approval"))
        back.until(r"\[y/N\]")
        back.type("y")
        assert back.code() == 0, back.output
        late = connect("--approval", str(root / "approval"))
        assert late.code() == 1, late.output
        ok("an approval that was taken back opens nothing")

        look.interrupt()
        look.code()
        again.interrupt()
        again.code()
        left = subprocess.run(["pgrep", "-f", str(root / "ssh_config")], capture_output=True, text=True).stdout
        assert not left, f"an ssh was left behind: {left}"

        fresh = connect("--minutes", "20")
        request = fresh.until(r"azu-request:[\w\s-]+\.")[0]
        fresh.type(approve(request).until(r"azu-approval:[\w\s-]+\.[\w\s-]+\.")[0])
        fresh.until("Open http")
        fresh.interrupt()
        fresh.code()
        last = json.loads(audit.read_text().splitlines()[-1])
        assert (last["action"], last["code"]) == ("dashboard.session_end", "left"), last
        ok("Ctrl-C ends the session in the app too, and leaves no ssh behind")

        # Names, keys and the app are remembered by now, and so is the approval.
        later = run("connect")
        later.until("Which app")
        later.type("")
        later.until("sam approved this until")
        later.until("Open http")
        later.interrupt()
        later.code()
        ok("azu connect and Enter open the dashboard again")

        other = run("connect", "production")
        other.until("sam approved this until")
        other.until("Open http")
        other.interrupt()
        other.code()
        other = run("connect", "production", "--reason", "Slow queries", "--minutes", "15")
        message = other.until(r"(?s)ana asks to look.*?azu-request:[\w\s-]+\.")[0]
        assert "for 15 minutes: Slow queries" in message, message
        trap = run("approve")
        trap.until("Paste the request")
        os.write(trap.fd, f"{message}\ny\ny\n".encode())
        trap.until(r"\[y/N")
        time.sleep(1.5)
        assert not select.select([trap.fd], [], [], 0)[0] and "azu-approval:" not in trap.output, f"a pasted line answered: {trap.output}"
        (root / "message").write_text(message)
        ahead = run("approve", "--request", str(root / "message"))
        time.sleep(0.2)
        os.write(ahead.fd, b"y\n")
        ahead.until(r"\[y/N")
        os.write(ahead.fd, b"y\nmore of the message\n")
        assert ahead.code() == 1 and "azu-approval:" not in ahead.output, f"what was pasted answered: {ahead.output}"
        trap.type("10")
        answer = trap.until(r"(?s)sam lets ana.*?azu-approval:[\w\s-]+\.[\w\s-]+\.")[0]
        assert "for 10 minutes" in answer, answer
        ok("a line pasted after the request does not answer for the approver, who gives less time")
        other.type(answer)
        other.until("Open http")
        other.interrupt()
        other.code()
        ok("the whole message can be pasted back")

        # Edit mode where somebody else has to sign: for the visit, and for each change.
        end(app)
        app = start_app(ANA=str(root / "ana.pub"), SAM=str(root / "sam.pub"), REMOTE_DASHBOARD_ENABLED="true", REMOTE_DASHBOARD_EDIT="tasks")
        wait_for(dashboard, app, app_log)
        editor = connect("--edit", "--no-open")
        given = approve(editor.until(r"azu-request:[\w\s-]+\.")[0])
        editor.type(given.until(r"azu-approval:[\w\s-]+\.[\w\s-]+\.")[0])
        assert "ask for changes" in given.output, given.output
        link = editor.until(r"Open (http://azu-[0-9a-f]+\.localhost:\d+/open/[\w-]+)")[1]
        origin = link.split("/open/")[0]
        cookie = fetch(link)[1]["Set-Cookie"].split(";")[0]
        status, _, said = fetch(f"{origin}/dev-dashboard/changes", Cookie=cookie, Origin=origin, X_Requested_With="azu-dashboard",
                                data=json.dumps({"kind": "tasks", "name": "users:unlock", "arguments": ["email=ada@example.com"]}))
        assert status == 201, said
        change = editor.until(r"azu-change:[\w\s-]+\.")[0]
        own = run("approve", "--as", "ana", "--key", str(root / "ana"))
        own.until("Paste the request")
        own.type(change)
        assert own.code() == 1 and "your own change" in own.output, own.output
        for key, outcome in (("eve", r"Nothing was changed\. This is not signed by somebody who may decide it"), ("sam", r"Done\.\n  \| unlocked ada@example\.com")):
            signed = approve(change, key=key, who=key).until(r"azu-signed:[\w\s-]+\.[\w\s-]+\.")[0]
            editor.type(signed)
            editor.until(outcome)
            if key == "eve":
                editor.output = ""
                time.sleep(3.1)
                assert fetch(f"{origin}/dev-dashboard/changes", Cookie=cookie, Origin=origin, X_Requested_With="azu-dashboard",
                             data=json.dumps({"kind": "tasks", "name": "users:unlock", "arguments": ["email=ada@example.com"]}))[0] == 201
                change = editor.until(r"azu-change:[\w\s-]+\.")[0]
        last = json.loads(audit.read_text().splitlines()[-1])
        assert (last["action"], last["person"], last["details"]["signed_by"]) == ("dashboard.change_result", "ana", "sam"), last
        ok("where the app has approvers, a change is made with their signature and not with one's own or a stranger's")
    except BaseException:
        print(app_log.read_text()[-2500:], file=sys.stderr)
        raise
    finally:
        for terminal in terminals:
            terminal.stop()
        for process in (app, server):
            process.terminate()
            process.wait(timeout=10)
