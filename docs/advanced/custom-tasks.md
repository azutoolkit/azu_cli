---
description: Define tasks in src/tasks and run them from the terminal, the dashboard or a server.
---

# Custom tasks

## Overview

A task is work a person starts by name, like a rake task in Ruby. It is compiled with your app, so it can use every model,
service and mailer, and a typo is a compile error.

<figure><img src="../assets/dev-dashboard/task-runner.png" alt="The Task Runner of the dev dashboard, with the tasks of an app and the output of one"><figcaption><p>The tasks of an app in the Task Runner of <code>/dev-dashboard</code>.</p></figcaption></figure>

```mermaid
flowchart LR
  Task[src/tasks/users/seed.cr] --> App[The app]
  App --> Terminal["azu task users:seed"]
  App --> Dashboard[Task Runner, in development]
  App --> Server["bin/tasks users:seed, on a server"]
```

## Quickstart

```bash
azu generate task users:seed count
```

This writes `src/tasks/users/seed.cr`, a spec for it, and once `src/tasks.cr`. Fill the block in:

{% code title="src/tasks/users/seed.cr" %}
```crystal
module Blog
  task "users:seed", "Create demo users", args: ["count"], needs: ["db:check"] do |task|
    count = task["count"]?.try(&.to_i) || 10
    count.times { |number| task.puts "created user #{number}" }
  end
end
```
{% endcode %}

- `args` names the arguments, in order. `task["count"]?` is nil when it was not given; `task["count"]` refuses to go on without it.
- `needs` names the tasks that run first, each once.
- `task.puts` prints where the task runs. `task.invoke "other:task"` runs another one.
- An exception ends the task with exit code 1.

## Run it

| Where | How |
| --- | --- |
| Terminal | `azu task users:seed 10` ([azu task](../command-reference/azu-task.md)) |
| Dashboard | The Task Runner at `/dev-dashboard`, in development |
| A server without a compiler | Build `crystal build --release src/tasks.cr -o bin/tasks`, then `bin/tasks users:seed 10` |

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

## Do's and don'ts

{% hint style="success" %}
Do make a task safe to run twice: a person can start it again after it failed half way.
{% endhint %}

{% hint style="danger" %}
Do not put secrets in a task's arguments: other programs on the machine can read them. Read them from the environment.
{% endhint %}

## Coming from Topia

Projects made with earlier versions of the CLI had a `src/tasks.cr` built on [Topia](https://github.com/azutoolkit/topia). It
keeps working. The app itself must not load Topia tasks, so when `src/tasks` holds some, `azu generate task` leaves the app
file alone and says what to do: move them out, then add `require "./tasks/**"` at the end of `src/<project>.cr`.
