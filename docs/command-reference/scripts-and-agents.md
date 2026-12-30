---
description: Drive the Azu CLI from a script, a CI job or an AI agent with azu context, azu commands, the --json option and the exit codes.
---

# Scripts and AI agents

Every command behaves the same on a pipe as on a terminal: it reads its options from one declared list, writes its data to stdout and its log lines to stderr, ends with a meaningful exit code, and never waits for an answer nobody can give. Two commands exist for a reader that is not a person: `azu context` describes the project and `azu commands` describes the CLI.

## Overview & visual demo

An agent (or a script) starts with `azu context --json` to learn what the project is, reads `azu commands --json` once to learn what the CLI can do, and then runs commands with `--json` and checks the exit code.

<figure><img src="../assets/terminal-ui/14-doctor.png" alt="azu doctor card with nine green checks and the summary 9 ok, 0 warn, 0 fail"><figcaption><p>What a person sees for <code>azu doctor</code>. With <code>--json</code>, or on a pipe, the same checks arrive as data and no card is drawn.</p></figcaption></figure>

```mermaid
flowchart LR
  A["azu context --json"] --> B["what the project is"]
  C["azu commands --json"] --> D["what the CLI can do"]
  B --> E["run a command with --json"]
  D --> E
  E --> F{"exit code"}
  F -->|0| G["read the document on stdout"]
  F -->|1| H["it failed: error.message"]
  F -->|2| I["the call was wrong: fix the arguments"]
```

## Quickstart & command syntax

```bash
azu context --json
azu commands --json
azu db:status --json
azu routes --json
azu doctor --json
azu verify --json
azu db:rollback --steps 2 --dry-run --json
azu db:drop --yes --json
azu generate scaffold Post title:string body:text --dry-run --json
azu generate scaffold Post title:string body:text --json
azu undo --json
azu agents:init
azu agents:init --mcp --dry-run
```

| Command or option | What it gives you |
| --- | --- |
| `azu context` | The project, read from its files: name, module, type, locked `azu`/`cql`/`joobq` versions, database adapter, migrations, models, routes as written in `src/endpoints`, jobs, channels, what `Azu.infrastructure` declares and the names in `.env.example` with `set` or not. Nothing is compiled, run or connected to. |
| `azu commands` | Every command with its aliases, description, options, examples and whether it takes `--json`; the generator types and field types; the exit codes. |
| `azu verify` | Format, compile, lint and specs, stopping at the first failure: `failed_step` and that step's diagnostics in one document. See [azu verify](azu-verify.md). |
| `azu agents:init` | Writes `AGENTS.md` and a `CLAUDE.md` that imports it into an existing project (`azu new` writes them unless `--no-agents`). `--mcp` adds `.mcp.json` for the Azu MCP server, `--dry-run` lists the files, `--force` replaces files that exist. |
| `--json` | Exactly one JSON document on stdout. Commands with data of their own print it (`routes`, `config`, `doctor`, `db:status`, `version`, `context`, `commands`, `jobs:*`, `generate`, `undo`, `test`, `verify`); every other command prints `{"ok", "command", "exit_code", "message", "output", "error"}`. |
| `--help` | The command's usage, options, notes and examples. It never runs the command. `azu help <command>` prints the same text. |
| `--yes`, `--force` | Skip the confirmation of a destructive command. Without a terminal and without the flag the command ends with exit code 2: it does not read an answer from stdin. |

Exit codes are the same for every command:

| Code | Meaning |
| --- | --- |
| `0` | It did what was asked. |
| `1` | It ran and failed: a migration error, a check that failed, a file that is missing. |
| `2` | The call was wrong: an unknown command or option, a bad value, or a confirmation that needs `--yes`. Nothing was changed. |

Commands that stream or need a terminal (`dev`, `serve`, `test`, `console`, `connect`, `joobq`, `jobs:worker`, `jobs:ui`, `completion`) do not accept `--json`.

## Realistic output

{% code title="terminal: azu db:status --json" %}
```json
{"database":"blog_development","environment":"development","adapter":"sqlite3","applied":1,"pending":0,"migrations":[{"version":"20261216162549","name":"create_posts","status":"applied","applied_at":"-"}],"problems":[],"warnings":[]}
```
{% endcode %}

*One line on stdout. The log lines a terminal would show go to stderr.*

{% code title="terminal: azu generate model Comment body:text --dry-run --json" %}
```json
{"dry_run":true,"written":false,"files":[{"path":"src/db/migrations/20261216171526_create_comments.cr","change":"new","lines":19},{"path":"src/db/schema.cr","change":"changed","lines":39},{"path":"src/models/comment.cr","change":"new","lines":13}],"undo":null}
```
{% endcode %}

*The plan: nothing is written with `--dry-run`. Without it the same document comes back with `"written":true` and `"undo":"azu undo"`, which reverts exactly these files.*

{% code title="terminal: azu db:drop --json (no terminal, no --yes)" %}
```json
{"ok":false,"command":"db:drop","exit_code":2,"error":{"kind":"usage","message":"Confirmation required: Drop database 'blog_development'? Pass --force (or --yes) to run without a prompt."}}
```
{% endcode %}

*The exit code is 2 and the database is untouched. `error.kind` is `usage` for exit code 2 and `failure` for exit code 1.*

{% code title="terminal: azu context --json (shortened)" %}
```json
{
  "v": 1,
  "project": {"name": "blog", "module": "Blog", "type": "web", "entry": "src/blog.cr"},
  "versions": {"azu": "1.0.7", "cql": "1.0.2", "joobq": "0.5.6"},
  "database": {"adapter": "sqlite", "schema": "BlogDB", "migrations": [{"version": "20261216162549", "name": "create_posts", "file": "src/db/migrations/20261216162549_create_posts.cr"}]},
  "models": [{"name": "Post", "table": "posts", "file": "src/models/post.cr"}],
  "routes": [{"method": "POST", "path": "/posts", "endpoint": "Blog::Posts::CreateEndpoint", "request": "Posts::CreateRequest", "response": "Azu::Response::Empty", "file": "src/endpoints/posts/create_endpoint.cr"}],
  "jobs": [],
  "channels": [],
  "infrastructure": [{"kind": "database", "name": "main", "variable": "DATABASE_URL", "engine": "postgres", "set": true}],
  "environment": [{"name": "CSRF_SECRET", "set": true}, {"name": "SESSION_SECRET", "set": false}],
  "agent_files": [],
  "next": {"discover": "azu commands --json", "routes": "azu routes --json", "migrations": "azu db:status --json", "health": "azu doctor --json", "test": "azu test", "verify": "azu verify --json"}
}
```
{% endcode %}

*`v` is the version of the document's shape; fields are only added within a version.*

## Do's and don'ts

{% hint style="info" %}
**Pro tip:** give an agent `azu context --json` as its first step. It costs milliseconds, and it names the files to read next.
{% endhint %}

{% hint style="info" %}
`AGENTS.md` is yours once written: add the project's own rules to it. `CLAUDE.md` only imports it, so every agent reads the same text.
{% endhint %}

{% hint style="success" %}
Check the exit code before the output. `2` always means the call itself was wrong and nothing happened, so it is safe to correct the arguments and run again.
{% endhint %}

{% hint style="warning" %}
The routes in `azu context` are the ones written in `src/endpoints`. Routes added by code (a mounted app, a scope) appear only in `azu routes --json`, which compiles the application.
{% endhint %}

{% hint style="danger" %}
Don't pipe `yes` into a destructive command. A confirmation is never read from a pipe: pass `--yes` when you mean it, and use `--dry-run` first where the command has it.
{% endhint %}

<details>

<summary>The shape of azu commands --json</summary>

```json
{
  "v": 1,
  "cli": "azu",
  "version": "0.1.62",
  "exit_codes": {"0": "success", "1": "failure", "2": "invalid usage: ..."},
  "commands": [
    {
      "name": "db:rollback",
      "aliases": [],
      "description": "Rollback the last migration(s)",
      "options": [{"names": ["-s", "--steps"], "value": "N", "description": "Roll back N migrations (default: 1)"}],
      "json": true,
      "examples": [],
      "usage": "azu db:rollback [options]"
    }
  ],
  "generators": ["scaffold", "model", "endpoint"],
  "generator_specs": [
    {
      "name": "scaffold",
      "aliases": [],
      "takes_name": true,
      "arguments": "[attr:type] [--spark]",
      "summary": "CRUD: model, migration, endpoints, services, requests, pages, templates",
      "example": "azu generate scaffold Post title:string content:text published:bool"
    }
  ],
  "field_types": ["string", "text", "int32"]
}
```

Every command lists its `options`, `new` and `generate` included. `generators` holds every name `azu generate` answers to; `generator_specs` describes each generator once, with its aliases.

</details>
