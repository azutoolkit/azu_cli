#!/usr/bin/env python3
"""End-to-end gate for `azu new --type agentic`: generate the project, run its specs, boot its server and its worker
and take refunds through them, as a person in a browser and an AI agent over MCP do.

    REDIS_URL=redis://localhost:6379/0 python3 scripts/e2e_agentic_app.py

Needs a Redis it may write to (E2E_REDIS_URL or REDIS_URL) and Crystal. Nothing is asked of a model: there is no key.
Env: AZU_BIN  the azu binary to test (default: bin/azu)   E2E_DB  sqlite (default), or postgresql or mysql with DATABASE_URL
     KEEP_TMP=1  keeps the project   E2E_REUSE  the directory of a kept one: skips generating and compiling
"""
import html
import json
import os
import re
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
AZU = os.environ.get("AZU_BIN", os.path.join(ROOT, "bin", "azu"))
REDIS = os.environ.get("E2E_REDIS_URL") or os.environ.get("REDIS_URL") or "redis://localhost:6379/0"
DB = os.environ.get("E2E_DB", "sqlite")
NAME = "e2e_desk"

# The app takes its secrets from the generated .env, and no model is asked: the caller's shell must not decide.
ENV = {key: value for key, value in os.environ.items()
       if key not in {"CSRF_SECRET", "SESSION_SECRET", "AGENT_TOKEN", "CRYSTAL_ENV", "AZU_ENV"} and not key.startswith("AI_")}
ENV.update(REDIS_URL=REDIS, NO_COLOR="1", AZU_UI="plain")
if DB == "sqlite":
    ENV.pop("DATABASE_URL", None)


def check(truth, message):
    if not truth:
        raise SystemExit(f"FAIL: {message}")
    print(f"ok: {message}", flush=True)


def run(argv, cwd, env=None, ok=True):
    result = subprocess.run(argv, cwd=cwd, env=env or ENV, capture_output=True, text=True)
    if ok and result.returncode != 0:
        raise SystemExit(f"FAIL: {' '.join(argv)} exited {result.returncode}\n{(result.stdout + result.stderr)[-6000:]}")
    return result


def together(jobs, cwd):
    """Runs the commands two at a time (one compile takes about 4 GB); each compiles with a cache of its own."""
    running = []
    for name, argv, extra in jobs:
        while sum(process.poll() is None for _, _, process in running) > 1:
            time.sleep(0.2)
        log = open(os.path.join(cwd, "..", f"{name}.log"), "w+")
        env = dict(ENV, CRYSTAL_CACHE_DIR=os.path.join(cwd, "..", f"cache-{name}"), **extra)
        running.append((name, log, subprocess.Popen(argv, cwd=cwd, env=env, stdout=log, stderr=log)))
    for name, log, process in running:
        code = process.wait()
        log.seek(0)
        check(code == 0, f"{name} passed" if code == 0 else f"{name} exited {code}\n{log.read()[-6000:]}")


def free_port():
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        return probe.getsockname()[1]


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *_args):
        return None


class Client:
    """A browser (cookies, forms) or an agent (a token). The session cookie is Secure; browsers send it to localhost."""

    def __init__(self, base, token=None):
        self.base, self.token, self.cookies, self.page = base, token, {}, ""
        self.opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect)

    def request(self, method, path, form=None, data=None):
        headers = {"Accept": "text/html"}
        body = None
        if form is not None:
            body = urllib.parse.urlencode(form).encode()
            headers["Content-Type"] = "application/x-www-form-urlencoded"
        elif data is not None:
            body = json.dumps(data).encode()
            headers.update({"Content-Type": "application/json", "Accept": "application/json, text/event-stream"})
        if self.token:
            headers["Authorization"] = f"Bearer {self.token}"
            headers["Accept"] = "application/json, text/event-stream"
        elif self.cookies:
            headers["Cookie"] = "; ".join(f"{name}={value}" for name, value in self.cookies.items())
        request = urllib.request.Request(self.base + path, data=body, method=method, headers=headers)
        try:
            answer = self.opener.open(request, timeout=20)
        except urllib.error.HTTPError as error:
            answer = error
        self.headers = answer.headers
        self.page = answer.read().decode()
        for line in answer.headers.get_all("Set-Cookie") or []:
            name, _, value = line.split(";", 1)[0].partition("=")
            self.cookies[name] = value
        return answer.status

    def get(self, path):
        return self.request("GET", path)

    def submit(self, page, path, **form):
        """Fetches *page* for its CSRF token, then posts the form."""
        self.get(page)
        token = re.search(r'name="_csrf" value="([^"]*)"', self.page)
        return self.request("POST", path, form={"_csrf": token[1] if token else "", **form})

    def tool(self, tool_name, **arguments):
        """Calls an MCP tool; the answer's structured content, or the error's text."""
        status = self.request("POST", "/mcp", data={"jsonrpc": "2.0", "id": 1, "method": "tools/call",
                                                    "params": {"name": tool_name, "arguments": arguments}})
        if status != 200:
            return status, self.page
        result = json.loads(self.page)["result"]
        return ("error" if result.get("isError") else "ok"), result.get("structuredContent") or result["content"]


# joobq 0.9.0 leaves a run alone for 30 s when two of its orchestrators reach for it at the same moment. It goes on by
# itself after that, so the limit is above it.
def eventually(message, probe, seconds=60):
    deadline = time.time() + seconds
    while time.time() < deadline:
        if probe():
            print(f"ok: {message}", flush=True)
            return
        time.sleep(0.25)
    raise SystemExit(f"FAIL: {message} (not within {seconds} s)")


def signed_in(base, email):
    person = Client(base)
    check(person.submit("/register", "/register", email=email, password="correct horse 1") == 303, f"{email} signs up")
    check(person.submit("/login", "/login", email=email, password="correct horse 1") == 303 and person.headers["Location"] == "/account",
          f"{email} signs in")
    return person


def add_agent(person, name):
    status = person.submit("/account/agents", "/account/agents", name=name)
    token = re.search(r'id="agent-token">([^<]+)<', person.page)
    check(status == 200 and token, f"the page shows the token of {name}")
    check(person.headers["Cache-Control"] == "no-store", "no browser keeps the page with the token")
    return html.unescape(token[1])


def card(person, order):
    person.get("/refunds")
    for section in person.page.split("<section")[1:]:
        if f"for order {order}<" in section:
            return section
    return ""


def decide(person, order, decision):
    path = re.search(r'action="(/refunds/\d+/decision)"', card(person, order))
    check(path, f"{order} can be decided")
    # The buttons show once the assessment is saved, a moment before the run waits for the answer. An answer in between is
    # refused, and the page says to try again: so does this. Any other refusal is left to the checks that follow.
    deadline = time.time() + 30
    while True:
        status = person.submit("/refunds", path[1], decision=decision)
        person.get("/refunds")
        if "Try again in a moment" not in person.page or time.time() > deadline:
            return path[1], status
        print(f"note: {order} was answered before its run waited; answering again", flush=True)
        time.sleep(0.25)


def flow(base, project, restart_worker):
    list_tools = {"jsonrpc": "2.0", "id": 1, "method": "tools/list"}
    check(Client(base).request("POST", "/mcp", data=list_tools) == 401, "/mcp answers nobody without a token")
    check(Client(base).request("POST", "/mcp/", data=list_tools) == 401, "nor does /mcp/")
    check(Client(base, "agt_" + "x" * 43).request("POST", "/mcp", data=list_tools) == 401, "/mcp answers no unknown token")
    for page in ("/account/agents", "/refunds"):
        visitor = Client(base)
        check(visitor.get(page) == 303 and visitor.headers["Location"] == "/login", f"{page} asks a visitor to sign in")

    # Emails of this run only: a database server may hold those of an earlier one.
    mark = str(int(time.time()))
    ada, bob = signed_in(base, f"ada{mark}@example.com"), signed_in(base, f"bob{mark}@example.com")
    token, other = add_agent(ada, "Support <b>assistant</b>"), add_agent(bob, "Bob's helper")
    ada.get("/account/agents")
    check(token not in ada.page and token[-4:] in ada.page, "the token is shown once, afterwards only its end")
    check("<b>assistant" not in ada.page, "an agent's name is escaped")
    if DB == "sqlite":
        stored = b"".join(open(os.path.join(project, "db", file), "rb").read() for file in os.listdir(os.path.join(project, "db")))
        check(b"Support" in stored and token.encode() not in stored, "the token is not in the database")
    forged = Client(base)
    forged.cookies = dict(ada.cookies)
    check(forged.request("POST", "/account/agents", form={"name": "x"}) == 403, "an agent is not created without the form's token")

    # A `text` field takes more than the 255 characters of a MySQL VARCHAR.
    body = "Ünicode and more. " * 60
    check(ada.submit("/articles/new", "/articles", title="Long", body=body) == 303, "a long text is saved")
    ada.get(urllib.parse.urlparse(ada.headers["Location"]).path)
    check(body.strip() in html.unescape(ada.page), "and read back whole")

    agent, stranger = Client(base, token), Client(base, other)
    agent.request("POST", "/mcp", data=list_tools)
    tools = sorted(tool["name"] for tool in json.loads(agent.page)["result"]["tools"])
    check(tools == ["refund_status", "request_refund"], "the agent is offered the two refund tools")
    asked = {"order_number": "A-1001", "amount_cents": 1250, "reason": "It arrived broken <script>alert(1)</script>"}
    state, refund = agent.tool("request_refund", **asked)
    check(state == "ok" and refund["status"] == "requested", f"the agent asks for a refund ({refund})")
    check(agent.tool("request_refund", **{**asked, "amount_cents": 999})[1]["amount_cents"] == 1250, "asking again gives the refund there is")
    check(agent.tool("request_refund", **{**asked, "amount_cents": 0})[0] != "ok", "an amount of nothing is refused")
    check(stranger.tool("refund_status", order_number="A-1001")[0] != "ok", "another person's agent cannot read it")

    eventually("the run waits for the person, without a model's key", lambda: "/decision" in card(ada, "A-1001"))
    check("<script>alert(1)" not in ada.page and "A model wrote" not in ada.page, "the reason is escaped, and no assessment is claimed")
    check("A-1001" not in card(bob, "A-1001"), "another person does not see it")
    path = re.search(r'action="(/refunds/\d+/decision)"', card(ada, "A-1001"))[1]
    check(bob.submit("/account/agents", path, decision="approve") == 404, "another person cannot decide it")
    check(agent.request("POST", path, form={"decision": "approve"}) in (303, 401, 403), "the agent cannot decide it")
    check(agent.tool("refund_status", order_number="A-1001")[1]["status"] == "requested", "and it still waits")

    # A run is kept in Redis: a worker that stops and starts again goes on with it.
    restart_worker()
    check(decide(ada, "A-1001", "approve")[1] == 303, "its person approves")
    eventually("the refund is issued", lambda: agent.tool("refund_status", order_number="A-1001")[1]["status"] == "issued")
    check(ada.submit("/account/agents", path, decision="decline") == 303, "a second answer is taken politely")
    check("decided already" in (ada.get("/refunds") and ada.page), "and changes nothing")

    reason = "Changed their mind, größer. " * 35
    state, refund = agent.tool("request_refund", order_number="A-1002", amount_cents=500, reason=reason)
    check(state == "ok", f"a reason of {len(reason)} characters is taken ({str(refund)[:200]})")
    eventually("the second refund waits", lambda: "/decision" in card(ada, "A-1002"))
    check(reason.strip() in html.unescape(card(ada, "A-1002")), "and shown whole")
    check(decide(ada, "A-1002", "decline")[1] == 303, "its person declines")
    time.sleep(3)
    check(agent.tool("refund_status", order_number="A-1002")[1]["status"] == "declined", "a declined refund is not issued")
    check(agent.tool("refund_status", order_number="A-1001")[1]["status"] == "issued", "the first is still issued")

    ada.get("/account/agents")
    revoke = re.search(r'action="(/account/agents/\d+)"', ada.page)[1]
    check(bob.submit("/account/agents", revoke, _method="delete") == 404, "another person cannot revoke the agent")
    check(ada.submit("/account/agents", revoke, _method="delete") == 303, "its person revokes the agent")
    check(agent.request("POST", "/mcp", data=list_tools) == 401, "a revoked agent is out at once")
    check(stranger.request("POST", "/mcp", data=list_tools) == 200, "the other agent is not")


class App:
    def __init__(self, project, work):
        self.project, self.work, self.running = project, work, {}

    def start(self, name, **extra):
        log = open(os.path.join(self.work, f"{name}-run.log"), "a")
        self.running[name] = subprocess.Popen([os.path.join(self.work, name)] + (["--worker"] if name == "worker" else []),
                                              cwd=self.project, env=dict(ENV, **extra), stdout=log, stderr=log)

    def stop(self, name):
        process = self.running.pop(name, None)
        if process and process.poll() is None:
            process.send_signal(signal.SIGTERM)
            try:
                process.wait(20)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()

    def restart(self, name):
        self.stop(name)
        self.start(name)

    def logs(self):
        for name in ("server", "worker"):
            path = os.path.join(self.work, f"{name}-run.log")
            if os.path.exists(path):
                print(f"--- {name} ---\n{open(path).read()[-3000:]}", file=sys.stderr)


def migrated(project, applied, pending, message):
    status = json.loads(run([AZU, "db:status", "--json"], project).stdout)
    check(status["applied"] == applied and status["pending"] == pending, message)


def migrate_again(project):
    """A database with migrations applied takes another one, and gives it back (cql before 1.2.8 could not on MySQL)."""
    run([AZU, "generate", "migration", "AddSummaryToArticles", "summary:text", "--yes"], project)
    run([AZU, "db:migrate"], project)
    migrated(project, 5, 0, "a second db:migrate applies the new migration")
    run([AZU, "db:rollback", "--yes"], project)
    migrated(project, 4, 1, "db:rollback takes it back")
    run([AZU, "db:migrate"], project)
    migrated(project, 5, 0, "and db:migrate applies it again")
    schema = open(os.path.join(project, "src", "db", "schema.cr")).read()
    check(all(re.search(rf"text :{column}\b.*sql_type: :text", schema) for column in ["body", "summary"]), "schema.cr keeps the type of a long text")


def build(work, project):
    run([AZU, "new", NAME, "--type", "agentic", "--db", DB, "--yes", "--no-git", "--author", "E2E", "--email", "e2e@example.com"], work)
    run(["crystal", "tool", "format", "--check", "src", "spec"], project)
    # Without the example, nothing of it is left and the project is whole.
    bare = ["--type", "agentic", "--no-example", "--db", DB, "--yes", "--no-git", "--author", "E2E", "--email", "e2e@example.com"]
    run([AZU, "new", "bare", *bare], work)
    run(["crystal", "spec"], os.path.join(work, "bare"))
    check(not run(["grep", "-rli", "refund", "src", "spec", "public/templates", "README.md"], os.path.join(work, "bare"), ok=False).stdout,
          "a project without the example is whole")
    run([AZU, "generate", "scaffold", "Article", "title:string", "body:text", "--yes"], project)
    run([AZU, "db:setup"], project)  # it rewrites src/db/schema.cr, which the others compile
    if DB != "sqlite":
        # The CLI's own connection to the server.
        run([AZU, "db:validate"], project)
        migrated(project, 4, 0, "db:status reads the applied migrations")
        migrate_again(project)
    together([
        ("specs", ["crystal", "spec"], {}),
        ("server", ["crystal", "build", "src/server.cr", "-o", os.path.join(work, "server")], {}),
        ("worker", ["crystal", "build", "src/worker.cr", "-o", os.path.join(work, "worker")], {}),
    ], project)


def main():
    work = os.environ.get("E2E_REUSE") or tempfile.mkdtemp(prefix="azu-agentic-")
    project = os.path.join(work, NAME)
    app = App(project, work)
    passed = False
    try:
        if not os.environ.get("E2E_REUSE"):
            build(work, project)

        # No key: development serves without the assessment, production does not boot.
        secrets = dict(ENV, CRYSTAL_ENV="production", PORT=str(free_port()), HOST="127.0.0.1", DATABASE_URL=ENV.get("DATABASE_URL", "sqlite3://./db/production.db"))
        refused = subprocess.run([os.path.join(work, "server")], cwd=project, env=secrets, capture_output=True, text=True, timeout=30)
        check(refused.returncode != 0 and "AI_API_KEY" in refused.stdout + refused.stderr, "production does not boot without AI_API_KEY")

        port = free_port()
        base = f"http://127.0.0.1:{port}"
        app.start("server", PORT=str(port))
        app.start("worker")
        eventually("the app answers", lambda: up(base))
        flow(base, project, lambda: app.restart("worker"))
        app.stop("worker")
        app.stop("server")

        # Without Redis there is no run, so there must be no refund either.
        port = free_port()
        base = f"http://127.0.0.1:{port}"
        app.start("server", PORT=str(port), REDIS_URL=f"redis://127.0.0.1:{free_port()}/0")
        eventually("the app answers without Redis", lambda: up(base))
        mark = str(int(time.time()))
        cleo = signed_in(base, f"cleo{mark}@example.com")
        agent = Client(base, add_agent(cleo, "Offline"))
        state, answer = agent.tool("request_refund", order_number="B-1", amount_cents=100, reason="No Redis here")
        check(state != "ok", f"without Redis the refund is refused ({str(answer)[:120]})")
        check(card(cleo, "B-1") == "" and "No refunds yet" in cleo.page, "and none is left behind")
        passed = True
        print("The agentic app passed")
    finally:
        for name in list(app.running):
            app.stop(name)
        if not passed:
            app.logs()
        if os.environ.get("KEEP_TMP") == "1" or os.environ.get("E2E_REUSE"):
            print(f"kept {work}")
        else:
            shutil.rmtree(work, ignore_errors=True)


def up(base):
    try:
        return Client(base).get("/login") == 200
    except (urllib.error.URLError, OSError):
        return False


if __name__ == "__main__":
    main()
