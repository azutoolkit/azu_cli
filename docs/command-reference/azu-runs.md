---
description: List, inspect, cancel and approve the application's durable runs (azu/runs) from the terminal.
---

# Durable runs commands

## Overview

`azu runs:list`, `runs:show`, `runs:cancel` and `runs:approve` work with the durable runs an application declares
with azu/runs (`Azu::Runs.define`): work in several steps that survives a restart, with approval steps a person
decides. They need azu 1.12.0 or later in `lib/azu` and the application's Redis (`REDIS_URL` from `.env`).

Each command compiles and loads `src/<project>.cr` (the server is not started) with a short script that asks
azu/runs and writes one JSON document. The script acts as the operator `cli:<your login name>` with the role
`operator`. It reads every run, since it holds the application's Redis anyway; an approval step's `by:` rule is
still asked of that operator.

<figure><img src="../assets/terminal-ui/19-dev-commands.png" alt="The Commands panel of azu dev, listing the commands it can run"><figcaption><p>The Commands panel of <code>azu dev</code>, which lists <code>runs:list</code> under Jobs in a project whose azu has durable runs (the screenshot was taken before it was added). The workspace also has a Runs view, on <code>R</code>, with azu 1.13.1 or later in the app.</p></figcaption></figure>

```mermaid
flowchart LR
  CLI[azu runs commands] --> Script[Compile a script against the app]
  Script --> Runs[azu/runs as the operator cli:user]
  Runs --> Redis[Application Redis]
  Worker[the app's runs worker] --> Redis
  Dev[azu dev Runs view] --> Telemetry[the app's telemetry: runs section]
```

{% hint style="info" %}
No command shows a run's input or output: only names, states, who started a run and errors.
{% endhint %}

## Quickstart

```sh
azu runs:list --status running
azu runs:show 3f2c9a1e-5b7d-4c1a-9e0f-2a6b8d4c1e77
azu runs:approve 3f2c9a1e-5b7d-4c1a-9e0f-2a6b8d4c1e77 ship
azu runs:cancel 3f2c9a1e-5b7d-4c1a-9e0f-2a6b8d4c1e77 --reason "wrong branch" --yes
```

| Command | What it does |
| --- | --- |
| `azu runs:list [--status STATE] [--limit N]` | The newest runs: id, definition, state, who started it (`(agent)` for an agent), the approval step it waits on, its age |
| `azu runs:show <run-id>` | One run: each step's state, attempts and error |
| `azu runs:cancel <run-id> [--reason TEXT] [--dry-run] [--yes]` | Cancels the run: steps that have not started never run. Without a terminal it needs `--yes` |
| `azu runs:approve <run-id> <step> [--decline] [--note TEXT]` | Shows the run, asks `[y/N]`, and sends the decision with `Azu::Runs.approve` |

`--status` takes `pending`, `running`, `completed`, `failed`, `terminated`, `cancelled`, `timed_out` or
`continued_as_new`. `runs:list`, `runs:show` and `runs:cancel` take `--json` and then print one document with
`"v": 1`.

## Realistic output

```text
$ azu runs:list
3f2c9a1e-5b7d-4c1a-9e0f-2a6b8d4c1e77  deploy  running  agent-7 (agent)  waits on ship  4m ago
9b1d0c2e-7a44-4f0e-8c9a-51d3e7f0a2b4  deploy  failed  ada  2h ago

$ azu runs:approve 3f2c9a1e-5b7d-4c1a-9e0f-2a6b8d4c1e77 ship
3f2c9a1e-5b7d-4c1a-9e0f-2a6b8d4c1e77  deploy  running  agent-7 (agent)  waits on ship  4m ago
  build  completed  attempts 1
  ship  waiting  attempts 0
Approve ship of run 3f2c9a1e-5b7d-4c1a-9e0f-2a6b8d4c1e77 as cli:ada? [y/N]: y
Approved ship of run 3f2c9a1e-5b7d-4c1a-9e0f-2a6b8d4c1e77
```

Exit codes: `0` done; `1` no such run, a refusal by azu/runs, a "no" to the question, or an application that
could not be loaded; `2` invalid usage, no terminal for `runs:approve`, or no `--yes` without a terminal for
`runs:cancel`.

## Do's and don'ts

- Do let an agent read runs: `azu runs:list --json` and `azu runs:show <id> --json` say which step waits.
- Don't script `azu runs:approve`: it needs a terminal and has no `--yes`. Without one it ends with exit code 2 and
  "approving is a person's decision: run it in a terminal".
- Do read azu's message when an approval is refused (exit code 1): the step is not waiting, the run finished, or
  the step's `by:` does not accept the operator.

{% hint style="warning" %}
The commands load the application's own code and use its Redis: run them in a checkout you trust, against the
environment you mean (`CRYSTAL_ENV`, `REDIS_URL`).
{% endhint %}
