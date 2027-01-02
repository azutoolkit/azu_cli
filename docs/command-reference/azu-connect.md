---
description: Look at production from your machine - the dev dashboard, read-only or with changes you sign, or a HUD of metric snapshots.
---

# azu connect

## Overview

Look at a deployed app from your machine, in one of two ways. Both are read-only, unless you [ask for changes](#change-something---edit) with
`--edit`. Neither loads the project.

| | `azu connect` | `--snapshot` |
| --- | --- | --- |
| Shows | The dev dashboard in your browser: requests, traces, errors, queries, jobs, the map | A HUD of metrics in the terminal |
| The app needs | `azu/dev/remote` and one setting | A collector that writes a file |
| Who may look | Whoever is on the app's list; if the app wants it, after somebody else approved | Whoever has the monitoring key |

## Quickstart: the dev dashboard

You need SSH to the machine the app runs on, and an Ed25519 SSH key. Say where the app is:

```sh
azu connect deploy@app-1.example.com
```

1. The first time `ssh` shows the fingerprint of the server and asks whether you trust it. Compare it with what your host publishes.
2. When the app has no dashboard yet, the command prints the one setting it needs, with your public key in it. Set it, restart the app, and
   run the command again. What the app's code needs is in
   [Inspect production from your machine](https://azutoolkit.org/docs/azu/how-to/deployment/inspect-production).
3. Say why you want to look: the app writes it down. `ssh-keygen` signs with your key, which may ask for a passphrase or a touch.
4. Your browser opens. The link is printed as well; it works once, in one browser. **Ctrl-C** ends the session, and so does its time.

From then on the name of the app is enough, and without one you choose from the apps you went to:

```sh
azu connect ledger --reason "Checkout answers 500" --minutes 30
```

### When somebody has to approve

An app can name approvers. Then the command first prints a **message** with your request, which is also on your clipboard:

```mermaid
flowchart LR
  You[azu connect] -- request --> Approver[azu approve]
  Approver -- signed approval --> You
  Browser[Your browser] --> Relay[azu connect, 127.0.0.1]
  Relay --> SSH[SSH tunnel]
  SSH --> App[Private listener of the app]
```

1. Send it to an approver, for example in chat.
2. They copy it, run [`azu approve`](azu-approve.md), read it, sign it, and send their answer back.
3. Copy the answer and press **Enter**. Pasting works too.

Neither text is a secret: the approval is worth nothing without your SSH key. It is remembered and works again until its time is over: after
a crash or a deploy run `azu connect` again. With another `--reason`, `--ticket` or `--minutes` it asks for a new one.

Your name has to be the one in the app's list then. `azu connect --setup` asks for it and prints your line for the list, in the form of the
app's code and of its environment.

<figure><img src="../assets/terminal-ui/remote-dashboard.png" alt="The dev dashboard of a production app, opened through azu connect"><figcaption><p>The dashboard of the app in <code>scripts/remote_dashboard/</code>, through <code>azu connect --dashboard</code>.</p></figcaption></figure>

| Option | What it does |
| --- | --- |
| `APP` | An SSH host, the `https://` address of the listener, or the name of an app you went to before |
| `--edit` | The page can ask for changes, and you sign each one here. See [below](#change-something---edit) |
| `--reason TEXT` | Why you want to look. The app's audit log keeps it, and an approver reads it. Asked for otherwise |
| `--minutes N` | For how long. Default: 60, with `--edit` 30, or the longest time the app allows when that is shorter |
| `--ticket TEXT` | The ticket or incident |
| `--setup` | For an app with approvers: prints your line for its list, and remembers your name and key |
| `--as NAME` | Your name in the app's list. Needed only when somebody has to approve; asked for once, then remembered |
| `--key PATH` | Your Ed25519 SSH key, then remembered. Default: `~/.ssh/id_ed25519_sk`, then `~/.ssh/id_ed25519` |
| `--no-open` | Prints the link and leaves the browser alone |
| `--approval FILE` | Reads the approval from a file |
| `--ssh HOST` | The SSH host the app runs on, the same as `APP`. The listener is reached on the host's `127.0.0.1` |
| `--url URL` | In place of `--ssh`: the listener behind a VPN (`https://`) or a port-forward (`http://127.0.0.1:7070`) |
| `--remote-port PORT` | The port of the listener on the host. Default: 7070 |

### Change something: `--edit`

An app can let some things be changed from its dashboard: tasks it marked for this, and feature flags. How to turn that on is in
[Change production from the dashboard](https://azutoolkit.org/docs/azu/how-to/deployment/change-production).

```sh
azu connect ledger --edit --reason "Ada is locked out"
```

When you press **Run** in the browser, nothing has changed yet. The terminal shows the whole change and waits:

```text
PRODUCTION  Ledger, https://ledger.example.com, instance web-1
Run the task users:unlock

  Task          users:unlock
  What it does  Lets somebody sign in again
  email         ada@example.com

Run the task users:unlock: make this change? [y/N]:
```

* **y** signs exactly this text with your SSH key, and the app makes the change. Anything else, or no answer in two minutes, drops it.
* The result is in the terminal and in the browser.
* Where the app has approvers, one of them signs in place of you: the command prints a message for them, and they run `azu approve`.

The browser can only ask. It cannot answer, and the relay takes no other request that changes something. A program on your machine that can
use your `ssh-agent` could sign as you, though: a hardware key that wants a touch is against that.

The SSH key that opens the tunnel can be another one than the key that signs. It needs nothing but the one port:

```text
restrict,port-forwarding,permitopen="127.0.0.1:7070" ssh-ed25519 <public-key> ana
```

What stays on your machine: the relay listens on `127.0.0.1` only, answers one browser, and hands on only the pages of the dashboard. Its
address is a new name below `localhost` each time, so that no other program on your machine gets the browser's cookie. The
key of the session is in memory and gone when the command ends; no key, token or page of the dashboard is written to a file. Your name, the
path of your key, the apps and the approvals that are not over are in `~/.local/state/azu/dashboard.json` (or below `$XDG_STATE_HOME`), for
your user only; delete it to be asked again. Forwardings that your
`~/.ssh/config` has for the host are opened too: give the dashboard a `Host` entry of its own when that is not wanted.

| It says | What to do |
| --- | --- |
| `ssh did not connect` | Try `ssh HOST` first: key, network |
| `REMOTE HOST IDENTIFICATION HAS CHANGED` | The server is another one than before. Find out why before you remove its old line from `~/.ssh/known_hosts` |
| `No dashboard to connect to` | Set what it printed and restart the app. If that is done: the app is switched off with `REMOTE_DASHBOARD_ENABLED=false`, does not load `azu/dev/remote`, or uses another port |
| `You are not on the list` | Add what it printed to `REMOTE_DASHBOARD_PEOPLE` and restart the app |
| `The app speaks version 2` | Update this CLI: `azu update` |
| `There is no remote dashboard here` | Something else answers on that port |
| `The app does not accept this approval` | Compare your name and key, and the approver's, with the list in the app; ask for a shorter time |
| Nothing is copied | On Linux it needs `wl-copy`, `xclip` or `xsel`. Over SSH there is no clipboard: copy and paste the text by hand |
| The browser does not find `azu-….localhost` | An older Safari does not know these names: open the link in Chrome, Edge or Firefox |
| `lets nothing be changed from here` | Set `REMOTE_DASHBOARD_EDIT` in the environment of the app, and restart it |
| `ben is in edit mode on this instance` | One person at a time: wait, or look without `--edit` |
| `The session has ended` in the browser | Its time is over, it was taken back, or the app was restarted. Run the command again |

## The metrics HUD: `--snapshot`

Inspect a deployment from your machine through verified SSH and a bounded snapshot file. This view is read-only: local generators, the console, session mutations, mail delivery, and job replay stay unavailable.

{% hint style="info" %}
This and everything below is about `--snapshot`. Provision the restricted SSH identity and publisher described below before
connecting. The CLI does not install or discover a production agent.
{% endhint %}

```mermaid
flowchart LR
  Metrics[Production metrics collector] --> File[Private atomic snapshot]
  Key[Restricted monitoring key] --> SSH[Verified SSH connection]
  File --> SSH
  SSH --> Filter[Freshness and metrics allowlist]
  Filter --> HUD[Local read-only HUD]
```

### Quickstart

Run the HUD on your own machine and read production metrics over authenticated SSH:

```sh
azu connect --ssh azu-production --snapshot /run/azu/monitor.json
```

This is a **read-only production monitor**. It does not deploy, generate code,
run migrations, replay jobs, execute SQL, open a remote shell, or load a production
Crystal interpreter. Local development commands remain available in
`azu dev`. The production header is always marked `READ ONLY`, and
the command/console shortcuts and menu entries are disabled.

## Realistic output

<figure><img src="../assets/terminal-ui/mission-control/production-theme-preview.png" alt="Read-only production HUD rendered with sample metrics"><figcaption><p>Actual read-only screen with illustrative metrics; this is not a capture of your production deployment.</p></figcaption></figure>

When connected, the status reads `SSH verified · snapshot current`. If verification,
access or freshness fails, it changes to `unavailable` and displays the retry delay.

## Do's and don'ts

Use a dedicated, server-restricted key and verify host fingerprints through your
infrastructure channel. Do not reuse an unrestricted deployment key or disable
host verification to make a connection succeed.

{% hint style="warning" %}
The server-side forced command is the authorization boundary. A general SSH key
can have privileges beyond those exercised by this read-only client.
{% endhint %}

## Provision a monitoring identity

Use your normal infrastructure management process to provision a monitoring
identity and an aggregate-metrics collector. The collector must publish the
snapshot as the monitoring identity, in a directory that untrusted users cannot
write. Directory mode `0700` and file mode `0600` are sufficient when both use the
same identity. Do not grant the account access to database credentials or the
application's environment just to obtain metrics.

Install a dedicated public key in this identity's `authorized_keys`. Enforce the
capability on the server, not only in the CLI:

```text
restrict,command="/usr/bin/cat -- /run/azu/monitor.json" ssh-ed25519 <public-key> azu-monitor
```

Use the actual absolute `cat` path on your server. Keep `authorized_keys` and its
parent directory protected from other users; use a root-managed
`AuthorizedKeysFile` when the collector should not be able to change authorization.
The forced command means this key can only read that one file, even from a
modified CLI. `restrict` disables PTY allocation and port, agent and X11 forwarding.
This requires a recent OpenSSH server supporting `restrict`. Also disable password
and keyboard-interactive authentication for this identity at the SSH server and
apply your organization's access logging, revocation and network restrictions.
The host/account and metrics source remain part of your trust boundary.

Configure your local SSH alias, using a dedicated key or an agent-backed,
passphrase-protected key:

```sshconfig
Host azu-production
  HostName production.internal.example
  User azumonitor
  IdentityFile ~/.ssh/azu_monitor_ed25519
  IdentitiesOnly yes
  StrictHostKeyChecking yes
  # ProxyJump bastion.example     # optional, per your infrastructure policy
```

Obtain and verify the server host-key fingerprint through your trusted deployment
or infrastructure channel before adding it to `known_hosts`. Merely downloading
a key with `ssh-keyscan` does not authenticate it. Unknown or changed keys fail
closed. Load an encrypted private key into your local agent before connecting;
the HUD does not prompt for passwords or passphrases and never forwards the agent.
Certificate-based identities and jump hosts use your OpenSSH configuration.

Rotate the dedicated client key by installing the replacement public key,
verifying access, then revoking the old key. Rotate host keys through your verified
infrastructure process and update `known_hosts`; never bypass host verification
to restore connectivity. No private key or access token is stored by azu_cli.

## Publish a sanitized snapshot

The production application/collector must provide fresh metrics. `azu connect`
does not discover a deployment or install an agent automatically. Copy the small,
standard-library-only helper
[`monitor_snapshot.cr`](../../src/azu_cli/integrations/monitor_snapshot.cr)
into your collector and call it from an existing supervised sampling loop:

```crystal
require "./monitor_snapshot"

# Replace these sample values with measurements from your existing metrics
# collector. Do not publish hard-coded values in production.
metrics = JSON.parse(%({
  "v": 1,
  "requests": {"total": 1200, "rps": 20, "p95_ms": 8.4},
  "sql": {"pool": {"in_flight": 3, "max": 20},
          "recent": [{"ms": 2.1, "pool_wait_ms": 0.2}]},
  "queues": [{"name": "default", "pending": 8, "processing": 3, "failed": 0}]
}))
AzuMonitor::Snapshot.publish("/run/azu/monitor.json", metrics)
```

Publish measured values every two to five seconds. Collect and publish a new
sample together; repeatedly timestamping cached data would disguise a stale
collector. The helper adds `captured_at` in UTC, allowlists numeric metrics,
redacts query statements and paths, writes a private temporary file in the same
directory, and atomically replaces the previous snapshot. Publisher failures
should be logged by your collector and retried with backoff; readers will reject
the old file after 30 seconds. Keep host clocks synchronized.

The client applies the allowlist again. It accepts request/SQL counts and latency
metrics, pool counters, redacted recent timings/status codes, and named queues
with pending/processing/failed counts. Negative and invalid numeric values are
discarded. Raw SQL, parameters, full URLs, account identifiers, headers, errors,
stack traces, arbitrary auth events and logs are excluded. Auth and DB schema
panes therefore remain unavailable in this first production transport.
Queue names must contain only letters, digits, `_`, `.`, `:`, or `-` and must not
encode personal information. Metrics themselves can be commercially sensitive;
the restricted account and host-key trust still matter.

The snapshot is monitoring data, not a durable audit log. Do not expose a debug/console HTTP endpoint in production to feed
this reader; to see the dev dashboard of a deployed app, use `azu connect` without `--snapshot`.

## Connection behavior and limits

* OpenSSH verifies and encrypts every connection. The CLI passes argv directly;
  the only remote command is a validated, quoted `cat -- /absolute/path`.
* Forwarding, local SSH commands, TTY allocation and connection-master reuse are
  disabled. Inherited environment forwarding is cleared. There is no insecure
  host-key override or plaintext fallback.
* Reads have a 10-second deadline, a 128 KiB capture cap and a maximum of 100
  recent rows/queues. Each snapshot opens a new connection, normally every two
  seconds; consider collector load when many operators connect.
* Snapshots older than 30 seconds or more than five seconds in the future are
  rejected. Failed connections clear the connected state and retry with bounded
  backoff up to 30 seconds. Old displayed values are marked disconnected/stale.
* **q** disconnects and terminates the active SSH process. There are no local
  listeners or tunnels to clean up. The CLI does not read the working directory's
  `.env` for `connect`.

If the screen says unavailable, verify the alias and dedicated key, trusted host
fingerprint, server-side forced command, file ownership/permissions and
`captured_at`. Raw SSH stderr and snapshot payloads are not shown in the HUD.
Use your SSH/server logs for detailed diagnosis without weakening these controls.

## Validation

Unit tests cover argument injection, review-before-execution, the read-only UI
boundary, payload redaction, snapshot freshness/size, and atomic publishing.
The opt-in loopback harness tests the real OpenSSH client/server without touching
your SSH configuration:

```sh
crystal build scripts/check_remote_monitor.cr -o /tmp/azu-monitor-check
python3 scripts/check_remote_monitor.py /tmp/azu-monitor-check
# Also exercise the actual connect command in a PTY, if bin/azu is built:
python3 scripts/check_remote_monitor.py /tmp/azu-monitor-check ./bin/azu
```

The dashboard and `azu approve` have a check of their own, with a real app, a private `sshd`, two people's keys and a browser:

```sh
python3 scripts/check_remote_dashboard.py ./bin/azu ../azu   # a clone of azutoolkit/azu with its shards
```

This validates the transport locally. Your production identity, authorization,
host keys, collector and network access must be provisioned and verified in your
actual deployment before connecting.
