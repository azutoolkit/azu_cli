---
description: List the tasks of your app and run one from the terminal.
---

# azu task

## Overview

Lists the tasks of your app, or runs one. A task is work you start by name: seeding, cleaning up, sending a report.
Tasks live in `src/tasks`, and `azu generate task` writes them. The command compiles and loads `src/<project>.cr`; the
server is not started.

<figure><img src="../assets/dev-dashboard/task-runner.png" alt="The Task Runner of the dev dashboard, with the tasks of an app and the output of one"><figcaption><p>The same tasks in the Task Runner of <code>/dev-dashboard</code>.</p></figcaption></figure>

```mermaid
flowchart LR
  Generate["azu generate task users:seed count"] --> File[src/tasks/users/seed.cr]
  File --> List[azu task]
  File --> Run["azu task users:seed 10"]
  Run --> Needs[The tasks it needs, once each]
  Needs --> Task[The task]
```

{% hint style="info" %}
Tasks need azu 1.38.0 or later: `shards update azu`.
{% endhint %}

## Quickstart

```bash
azu generate task users:seed count
azu task                       # list them
azu task users:seed 10         # run one
azu task users:seed count=10   # the same, naming the argument
azu task --json                # the list, for a script
```

Write `--` before an argument that starts with a dash: `azu task accounts:adjust -- -5`.

## Realistic output

```text
$ azu task
db:check            Fail when the database is away
users:seed [count]  Create demo users
$ azu task users:seed 2
database ok
created user 0
created user 1
$ azu task users:sed
No task is named "users:sed", did you mean users:seed?
```

| Exit code | Meaning |
| --- | --- |
| 0 | Done |
| 1 | The task failed, or the app does not compile |
| 2 | There is no such task, or its arguments are wrong |

`azu task --json` prints `{"v": 1, "tasks": [{"name", "description", "arguments", "needs"}]}`. With a task's name, `--json`
prints the usual envelope, with what the task printed in `output`.

## Do's and don'ts

{% hint style="success" %}
Do build `src/tasks.cr` for a server without a compiler: `crystal build --release src/tasks.cr -o bin/tasks`.
{% endhint %}

{% hint style="danger" %}
Don't put secrets in a task's arguments: other programs on the machine can read them.
{% endhint %}

## See also

- [Custom tasks](../advanced/custom-tasks.md), for how to write one
