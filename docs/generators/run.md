---
description: Generate a durable run - steps that survive a restart and can wait days for a person to decide.
---

# Durable run

`azu generate run` writes work of several steps on azu's `azu/runs`. Each finished step is kept in Redis, so a worker
that restarts goes on where it stopped. A step can be a person's decision; an AI agent can never make it.

## Overview & visual demo

<figure><img src="../assets/terminal-ui/12-generate-written.png" alt="azu generate after writing: the written files with line counts"><figcaption><p>After Enter, <code>azu g</code> lists the files it wrote and their line counts.</p></figcaption></figure>

```mermaid
flowchart LR
  A["azu g run Refund prepare confirm:approval issue"] --> B["src/runs/refund_run.cr"]
  B --> P["prepare"] --> W{"confirm: a person decides"}
  W -- yes --> I["issue"]
  W -- no --> X["the run fails"]
```

{% hint style="warning" %}
It needs azu 1.25 or newer, which a new project requires. In an older project the command stops, says so and writes
nothing: set `version: ">= 1.25.0, < 2.0"` for azu in `shard.yml`, run `shards update azu` and run it again. It also needs [JoobQ](joobq.md) 0.9 and
Redis; without JoobQ the command names `azu generate joobq` and writes nothing.
{% endhint %}

## Quickstart & command syntax

```bash
azu g run Refund prepare confirm:approval issue
```

| Argument or option | Meaning | Default |
|---|---|---|
| `name` | What the run does: `Refund` gives `RefundRun` | required |
| `steps` | In order. `name` is a step you write, `name:approval` waits for a person | one step |
| `--force` | Replace a run that exists | off |

Start it, let a person decide, and run the worker that does the steps:

```crystal
id = RefundRun.start(refund.id, principal: principal!)
Azu::Runs.approve(id, "confirm", principal: principal!)
```

```bash
azu jobs:worker
```

`azu runs:list`, `azu runs:show` and `azu runs:approve` do the same from a terminal.

## Realistic output

```text
src/runs/refund_run.cr
spec/runs/refund_run_spec.cr
src/initializers/runs.cr    once
src/worker.cr               starts the runs worker, once
src/<project>.cr            one require, once
```

{% code title="src/runs/refund_run.cr" %}
```crystal
module Blog
  # The durable run `refund`. Each finished step is kept in Redis, so a worker that restarts goes on
  # where the last one stopped.
  #
  #   RefundRun.start(id, principal: principal!)
  #   Azu::Runs.approve(RefundRun.run_id(id), "confirm", principal: principal!)
  #
  # A step can run twice (delivery is at least once): give an outside effect `Azu::Runs.current.dedupe_key`.
  module RefundRun
    NAME = "refund"

    # What the run is started with. Keep ids here and load the record in the step: this is stored in Redis.
    struct Input
      include JSON::Serializable

      getter id : Int64
    end

    class PrepareStep
      def perform(input : Input, context : JoobQPro::Workflows::ActivityContext) : String
        # Write the step here and give what later steps need. Until then the run fails, without a retry.
        raise JoobQPro::Workflows::NonRetryableError.new("refund: prepare is not written yet")
      end
    end

    class IssueStep
      def perform(input : Input, context : JoobQPro::Workflows::ActivityContext) : String
        # Write the step here and give what later steps need. Until then the run fails, without a retry.
        raise JoobQPro::Workflows::NonRetryableError.new("refund: issue is not written yet")
      end
    end

    Azu::Runs.define NAME, timeout: 7.days do
      step :prepare, PrepareStep, input: input, retry: retry_policy(attempts: 3)
      # Any person may decide, an agent never. Name who: by: Azu::Access.role("approver")
      approval :confirm, timeout: 2.days
      step :issue, IssueStep, input: input, retry: retry_policy(attempts: 3)
    end

    # The run's id comes from the record's, so starting it again for the same record does nothing.
    def self.run_id(id : Int64) : String
      "#{NAME}-#{id}"
    end

    def self.start(id : Int64, principal : Azu::Auth::Principal) : String
      Azu::Runs.start(NAME, {id: id}, principal: principal, id: run_id(id))
    end
  end
end
```
{% endcode %}

A step you have not written fails the run at once, so an empty step never looks done. When `src/worker.cr` is not the
one `azu new` writes, it is left alone and the command shows the lines to add.

## Do's and don'ts

{% hint style="success" %}
Do pass `Azu::Runs.current.dedupe_key` to a payment or mail provider: a step can run twice.
{% endhint %}

{% hint style="danger" %}
Don't put personal data in the input. It is stored in Redis: pass an id and load the record in the step.
{% endhint %}

## See also

- [JoobQ](joobq.md)
- [Durable runs reference](https://github.com/azutoolkit/azu/blob/master/docs/reference/api/runs.md)
