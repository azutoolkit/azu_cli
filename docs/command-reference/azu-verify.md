---
description: Check that a change is done in one run - format, compile, contracts, models, verified types, lint and specs - with one JSON document for scripts and agents.
---

# azu verify

`azu verify` answers one question: is this change done? It runs the checks a project's CI runs, and compares what the app promises with its lockfile, in order, and stops at the first one that fails. With `--json` the answer is one document on stdout, so a script or an AI agent reads the result instead of parsing each tool's output.

## Overview & visual demo

<figure><img src="../assets/terminal-ui/19-dev-commands.png" alt="The Commands panel of azu dev, listing the commands it can run"><figcaption><p>The Commands panel of <code>azu dev</code>, which lists <code>verify</code> under App in this release (the screenshot was taken before it was added). <code>azu verify</code> on its own prints plain lines, shown below.</p></figcaption></figure>

```mermaid
flowchart LR
  A["azu verify"] --> F["format: crystal tool format --check src spec"]
  F -->|ok| C["compile: crystal build --no-codegen -f json main"]
  C -->|ok| K["contracts: compared with azu.contracts.lock"]
  K -->|ok| M["models: azu/verify on the runs and route access rules"]
  M -->|ok| V["verified: the rules for @[Azu::Verified] types"]
  V -->|ok| L["lint: ameba, when lib/ameba is installed"]
  L -->|ok| S["specs: crystal spec, CRYSTAL_ENV=test"]
  S -->|ok| OK["exit 0"]
  F -->|failed| X["the later steps are skipped, exit 1"]
  C -->|failed| X
  K -->|failed| X
  M -->|failed| X
  V -->|failed| X
  L -->|failed| X
  S -->|failed| X
```

## Quickstart & command syntax

```bash
azu verify
azu verify --json
azu verify --skip specs
azu verify --skip lint,specs --json
```

| Option | Meaning | Default |
| --- | --- | --- |
| `--skip STEP` | Leave out a step: `format`, `compile`, `contracts`, `models`, `verified`, `lint`, `specs`. Repeat it, or separate the steps with commas. An unknown step is refused with exit code 2 | none |
| `--json` | One JSON document on stdout; what the tools print goes to stderr | off |

| Step | Runs | A failed step carries |
| --- | --- | --- |
| `format` | `crystal tool format --check` on `src` and `spec` | `files`: the files the formatter would change |
| `compile` | `crystal build --no-codegen -f json <main>`, where main is the first target in `shard.yml`, else `src/<name>.cr` | `diagnostics`: the compiler's own JSON, and `error`: its last entry, the root cause |
| `contracts` | Loads the app (`src/<name>.cr`, the server is not started) and asks `azu/contract` for its promises: every `expects`/`ensures`/`invariant` contract, every request `validate` rule and the OpenAPI document. They are compared, by SHA-256, with `azu.contracts.lock`. Skipped without that file, or with an azu older than 1.11.0 | `error`: `spec_mutation`, and `changes`: `symbol`, `kind`, `change` (`added`, `removed`, `changed`), `before`, `after` |
| `models` | Loads the app the same way and asks [`azu/verify`](https://azutoolkit.org/docs/azu/reference/api/verify) what it finds without running anything. It reads the durable runs: a run that never ends, a wait with no timeout, a step left undone when a later one fails. It reads the access rules of every route: a privileged route without MFA, a write an agent can make for no person, a public write that skips CSRF. An error that no `Verify.exempt` or `@[Azu::Verify::Exempt]` mutes fails the step; warnings are listed and pass. Skipped with an azu older than 1.14.0 | `findings`: `check`, `subject`, `message`, `severity` (`error`, `warning`), `handler`, `exempt`; `errors` and `warnings`: the counts that are not exempt |
| `verified` | Parses `src/**/*.cr` (only the parser runs) and holds each type marked `@[Azu::Verified]` to the rules in the table below. Skipped when no type is marked | `types`: how many are marked, and `issues`: `file`, `line`, `rule`, `message`, `type` |
| `lint` | Ameba (`bin/ameba`, else `lib/ameba`) with `--format json src`. Without Ameba the step is skipped | `issues`: `file`, `line`, `column`, `rule`, `severity`, `message` |
| `specs` | `crystal spec` with `CRYSTAL_ENV=test`, as `azu test` runs it. Skipped without a `spec` directory | the fields of `azu test --json`: `compiled`, `examples`, `failures`, `failed`, ... |

The rules of the `verified` step. Each one names a way code can fail at run time that the compiler does not catch, or an outside effect a reviewer should see spelled out. Mark the types where a mistake costs most: money, permissions, what an agent may do.

| Rule | Refuses | Instead |
| --- | --- | --- |
| `not_nil` | `not_nil!` | Handle the nil case: `if x = ...`, `\|\|`, `try` |
| `cast` | `.as(...)` | `.as?`, or `case ... in` |
| `uninitialized` | An `uninitialized` variable | Give it a value |
| `rescue_all` | A bare `rescue`, or `rescue Exception` | Name the exceptions this code can handle |
| `sql_text` | An interpolated string passed to `exec`, `query`, `query_one`, `query_all`, `query_each` or `scalar` | Bound parameters |
| `process` | `Process.run`, `Process.new`, `Process.exec`, `system`, backticks | Do it outside the verified type |
| `sleep` | `sleep` | A run's timer step, or a timeout |

The rules read what the code says, not what it resolves to. A reopening of the type without the annotation is not checked.

Exit codes: `0` every step passed or was skipped, `1` a step failed, `2` the call was wrong (an unknown option or step).

## Realistic output

{% code title="terminal: azu verify --json, a type error" %}
```json
{
  "v": 1,
  "ok": false,
  "exit_code": 1,
  "failed_step": "compile",
  "duration_seconds": 6.12,
  "steps": [
    {"name": "format", "ok": true, "duration_seconds": 0.41},
    {"name": "compile", "ok": false, "duration_seconds": 5.71, "main": "src/blog.cr",
     "diagnostics": [{"file": "src/services/posts/create_service.cr", "line": 9, "column": 7, "size": 5, "message": "undefined method 'titel' for Blog::Posts::CreateRequest"}],
     "error": {"file": "src/services/posts/create_service.cr", "line": 9, "column": 7, "size": 5, "message": "undefined method 'titel' for Blog::Posts::CreateRequest"}},
    {"name": "contracts", "ok": false, "skipped": "earlier failure", "duration_seconds": 0.0},
    {"name": "models", "ok": false, "skipped": "earlier failure", "duration_seconds": 0.0},
    {"name": "verified", "ok": false, "skipped": "earlier failure", "duration_seconds": 0.0},
    {"name": "lint", "ok": false, "skipped": "earlier failure", "duration_seconds": 0.0},
    {"name": "specs", "ok": false, "skipped": "earlier failure", "duration_seconds": 0.0}
  ]
}
```
{% endcode %}

*`v` is the version of the document's shape; fields are only added within a version. A step that did not run has `skipped` with the reason: `earlier failure`, `--skip`, `ameba is not installed`, `no spec directory`, `no type is marked @[Azu::Verified]`, or that the installed azu is too old for contracts (1.11.0) or models (1.14.0), or for contracts that the lockfile is missing.*

{% code title="terminal: azu verify" %}
```text
ok      format (0.4s)
FAILED  compile: src/services/posts/create_service.cr:9:7 undefined method 'titel' for Blog::Posts::CreateRequest
skipped contracts: earlier failure
skipped models: earlier failure
skipped verified: earlier failure
skipped lint: earlier failure
skipped specs: earlier failure
```
{% endcode %}

### A promise changed

An agent made a test pass by loosening a rule in `Blog::SignUpRequest`. The code compiles and the specs pass, but what the app promises is no longer what was reviewed:

{% code title="terminal: azu verify" %}
```text
ok      format (0.4s)
ok      compile (5.2s)
FAILED  contracts: 1 promise(s) changed (spec_mutation); review them, then run azu contracts:accept
changed Blog::SignUpRequest.name
  - {presence: true, size: 2..50}
  + {presence: true, size: 1..500}
skipped models: earlier failure
skipped verified: earlier failure
skipped lint: earlier failure
skipped specs: earlier failure
```
{% endcode %}

### A run can wait forever

An agent added an approval to a durable run and forgot its timeout. Nothing fails until a run waits for a decision nobody sends:

{% code title="terminal: azu verify" %}
```text
ok      format (0.4s)
ok      compile (5.3s)
ok      contracts (6.1s)
FAILED  models: 1 error(s), 1 warning(s)
error   runs.waits publish/ship: approval :ship waits for a decision with no timeout, and the run has none: give the step `timeout:` or the run a timeout
warning access.agent_writes POST /api/posts: changes something, is open to agents and does not `require_delegation`: an agent can do it for no person
skipped verified: earlier failure
skipped lint: earlier failure
skipped specs: earlier failure
```
{% endcode %}

Fix the error, or mute a check that does not apply with a reason: `Azu::Verify.exempt("access.agent_writes", "POST /api/*", because: "...")`, or `@[Azu::Verify::Exempt("access.agent_writes", because: "...")]` on the endpoint. An exempt finding is still listed, with its reason.

`azu contracts:accept` shows the same lines, asks, and writes the new lockfile; `--dry-run` only shows them, and without a terminal it needs `--yes`. Commit `azu.contracts.lock`: it is what the next review compares with.

```bash
azu contracts:accept --dry-run
azu contracts:accept
azu contracts:accept --yes --json
```

With `--json` it prints `{v, file, dry_run, written, changes}`. Exit codes: `0` written or nothing to accept, `1` the app could not be loaded or its azu cannot list contracts, `2` invalid usage or no `--yes` without a terminal.

## Do's and don'ts

{% hint style="info" %}
**Pro tip:** tell an agent to finish with `azu verify --json` and to read `failed_step` and the failing step's fields. `azu new` writes that rule into the project's `AGENTS.md`.
{% endhint %}

{% hint style="success" %}
Fix the step that failed and run `azu verify` again: the steps are ordered from the cheapest to the slowest, so the next failure is found as soon as possible.
{% endhint %}

{% hint style="warning" %}
`azu verify` does not build the release binary. Run `shards build` as well before you call a change done.
{% endhint %}

{% hint style="danger" %}
Don't let an agent run `azu contracts:accept`: accepting a changed promise is the review. An agent shows the changes and leaves the writing to a person.
{% endhint %}

{% hint style="danger" %}
Don't let an agent add a `Verify.exempt` or an `@[Azu::Verify::Exempt]` to get a green run: muting a check is a decision for a person, like accepting a contract.
{% endhint %}

{% hint style="danger" %}
Don't `--skip` a step to get a green run. A skipped step is reported as skipped, and the check it stands for has not happened.
{% endhint %}
