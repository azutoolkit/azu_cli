# Azu CLI Reference

Every command, its options and examples. The part between the markers is written by the CLI from the commands
themselves (`make reference`), and a spec fails when it differs from them: change a command, then regenerate.
`azu help <command>` and `azu <command> --help` add each command's notes; the pages under [docs/](docs/) explain.
`azu --help` and `azu --version` are not options: use `azu help` and `azu version`.

<!-- BEGIN GENERATED: azu commands --format markdown (make reference) -->

Every command takes `--help` (usage, options, notes and examples; it never runs the command) and
`--ui MODE` (`rich`, `plain` or `json`). With `--json` a command prints exactly one JSON document on stdout;
these stream or need a terminal and do not take it: `help`, `serve`, `dev`, `connect`, `approve`, `console`, `mcp`, `joobq`, `jobs:worker`, `jobs:ui`, `runs:approve`, `completion`.

Exit codes: `0` success; `1` failure; `2` invalid usage: an unknown option, a bad value, or a confirmation nobody can answer.

## Project

### `azu new <project-name> [options]`

Create a new Azu project

| Option | Description |
| --- | --- |
| `--name NAME` | Project name |
| `--module MODULE` | Module name (PascalCase) |
| `--author AUTHOR` | Author name |
| `--email EMAIL` | Author email |
| `--license LICENSE` | License (MIT, Apache-2.0, GPL-3.0, etc.) |
| `--type TYPE` | Project type (web, api, cli, agentic) [default: web] |
| `--api` | Create API project (shorthand for --type api) |
| `--db DATABASE` | Database adapter (postgresql, mysql, sqlite) [default: sqlite] |
| `--test TEST` | Test framework (spec, minitest) [default: spec] |
| `--ci CI` | CI setup ("GitHub Actions" or "None") [default: GitHub Actions] |
| `--no-ci` | Skip the CI workflow |
| `--frontend FRONTEND` | Frontend (tailwind, vite, inertia-react, inertia-vue, inertia-svelte; web projects) [default: tailwind] |
| `--native` | Desktop app for macOS and Linux: SQLite, no JoobQ, inertia-react unless --frontend says else; asks nothing |
| `--docker` | Generate a Dockerfile and .dockerignore (web and api projects) |
| `--no-docker` | Skip Docker support |
| `--git` | Initialize Git repository [default] |
| `--no-git` | Skip Git initialization |
| `--example` | Include example code [default] |
| `--no-example` | Skip example code |
| `--joobq` | Include JoobQ for background jobs [default] |
| `--no-joobq` | Skip JoobQ integration |
| `--no-agents` | Skip AGENTS.md and CLAUDE.md (the guide for AI coding agents) |
| `--yes` | Non-interactive mode (use defaults) |

```bash
azu new blog
azu new shop --frontend inertia-react --yes
azu new shop_api --type api --db postgresql --yes
azu new support --type agentic --yes
azu new notes --native
azu new tool --type cli --no-git --yes --json
```

### `azu init`

Initialize Azu in existing project

```bash
azu init
```

### `azu serve [options]`

Start development server with hot reloading (alias: `server`, `s`)

| Option | Description |
| --- | --- |
| `-p PORT, --port PORT` | Port (default: PORT, else 4000) |
| `-h HOST, --host HOST` | Address to bind (default: HOST, else the app's own) |
| `-e NAME, --env NAME` | Environment (default: CRYSTAL_ENV, else development) |
| `--no-watch` | Do not rebuild and restart when a file changes |
| `-v, --verbose` | Show the app's own output |

### `azu dev [options]`

Run the app, rebuilding and restarting it when the code changes

| Option | Description |
| --- | --- |
| `--port PORT` | PORT for the app (default: your environment or .env, else the app's 4000) |
| `--host HOST` | HOST for the app (default: your environment or .env, else the app's) |
| `--env NAME` | CRYSTAL_ENV for the app (default: your environment or .env, else development) |
| `--debounce MS` | Quiet time before a change is acted on (default 300) |
| `--interval MS` | Polling interval (default 250) |
| `--native` | Run the app in its desktop window instead of on a port (azu generate native) |
| `--snapshot PATH` | Export telemetry atomically in a private directory for MCP |

```bash
azu dev
azu dev --port 3000
azu dev --debounce 800
azu dev --native
```

### `azu connect [APP] [options]`

Look at production from this machine: the dev dashboard, or a HUD of metrics

| Option | Description |
| --- | --- |
| `--edit` | Ask for changes too, such as running a task: you sign each one here before it is made |
| `--reason TEXT` | Why you want to look, which the app writes down (asked for otherwise) |
| `--minutes N` | For how long (default: 60, with --edit 30) |
| `--ticket TEXT` | The ticket or incident this is about |
| `--setup` | The first time: shows the line with your name and key for the app's configuration |
| `--as NAME` | Your name in the app's list (remembered) |
| `--key PATH` | Your Ed25519 SSH key (remembered; default: ~/.ssh/id_ed25519_sk or id_ed25519) |
| `--no-open` | Print the link instead of opening the browser |
| `--approval FILE` | Read the approval from a file instead of asking |
| `--ssh TARGET` | The SSH destination, such as monitor@production; the same as APP |
| `--url URL` | In place of --ssh: the listener behind a VPN or a port-forward; the same as APP |
| `--remote-port PORT` | The port of the listener on the host (default: 7070) |
| `--dashboard` | The dev dashboard, which is what you get without --snapshot |
| `--snapshot PATH` | With --ssh: a HUD of the metrics in this file on the host, such as /run/azu/monitor.json |

```bash
azu connect deploy@app-1.example.com
azu connect
azu connect ledger --reason "Checkout answers 500" --minutes 30
azu connect ledger --edit
azu connect --url http://127.0.0.1:7070 --ticket OPS-7
azu connect --ssh monitor@production --snapshot /run/azu/monitor.json
```

### `azu routes [options]`

List the routes of the application

| Option | Description |
| --- | --- |
| `--format FORMAT` | table (default) or json |
| `--method METHOD` | Only routes of this HTTP method (HEAD and OPTIONS routes Azu adds are hidden unless asked for) |
| `--path TEXT` | Only routes whose path contains TEXT |

```bash
azu routes
azu routes --method POST
azu routes --path /posts --json
```

### `azu console`

Open Crystal's interpreter with the application loaded

```bash
azu console
```

### `azu config [options]`

Show the configuration of the application

| Option | Description |
| --- | --- |
| `--format FORMAT` | table (default) or json |
| `--section NAME` | Only one section, such as server, database or limits |

```bash
azu config
azu config --section database
azu config --json
```

### `azu doctor [options]`

Check the Crystal toolchain, dependencies, database, environment and port

```bash
azu doctor
azu doctor --json
```

### `azu test [options] [spec paths]`

Run the project's specs (as CRYSTAL_ENV=test) (alias: `t`)

| Option | Description |
| --- | --- |
| `-w, --watch` | Run again when a watched file changes |
| `-f TEXT, --filter TEXT` | Run the examples whose description contains TEXT |
| `-v, --verbose` | Print each example's description |

```bash
azu test
azu test spec/models --filter User
azu test --json
```

## Generators

### `azu generate <type> <name> [attributes] [options]`

Generate code from templates (alias: `g`)

| Option | Description |
| --- | --- |
| `--force` | Overwrite existing files |
| `--redis URL` | JoobQ Redis URL without credentials |
| `--queue NAME` | JoobQ queue name |
| `--workers N` | JoobQ workers per queue |
| `--no-example` | Skip the JoobQ example job and queue |
| `--social PROVIDERS` | Authentication: social sign-in (github,google,microsoft,discord) |
| `--percentage N` | Feature flag: on for N% of the scopes asked about |
| `--owner COLUMN` | Policy: the column with the id of the person a record belongs to |
| `--output PATH` | Client: the file to write (default: frontend/api/client.ts) |
| `--read-only` | MCP tool: it only reads, so it is served as a GET |
| `--spark` | Generate a database-backed live CRUD scaffold |
| `--inertia` | Generate a scaffold whose pages are Inertia page components |
| `--direct-uploads` | Scaffold: the form sends files to the storage service itself, not through the app |
| `--page` | Include a runnable demo page for a Spark component |
| `--api-only` | Generate API-only components |
| `--web-only` | Generate web-only components |
| `--skip-tests` | Do not generate the migration (generate model) |
| `--skip COMPONENTS` | Skip specific components (comma-separated): model,endpoint,request,response,template,migration,page,service |
| `--strategy STRATEGY` | Authentication strategy (session) |
| `--type TYPE` | Generator-specific type |
| `--env ENV` | Seed environment (development) |
| `--record RECORD` | Record type for validators |
| `--dry-run` | Show the files it would write, write nothing |
| `--yes` | Write without asking (after the preview on a terminal) |
| `--check` | Type-check the project with the generated files before writing (client: exit 1 when the file is out of date, write nothing) |

```bash
azu generate scaffold Post title:string content:text
azu generate model User email:string --dry-run --json
azu generate scaffold Post title:string --skip template,page
azu generate middleware ApiGuard --type authentication --yes
```

### `azu undo [options]`

Revert the files of the last azu generate

| Option | Description |
| --- | --- |
| `--dry-run` | Show what it would do |
| `--list` | List the records, newest first |

```bash
azu undo --dry-run
azu undo
azu undo --list
```

### Generator types

| `azu generate ...` | Writes | Example |
| --- | --- | --- |
| `scaffold <name> [attr:type] [--spark\|--inertia\|--direct-uploads]` | CRUD: model, migration, endpoints, services, requests, pages, templates | `azu generate scaffold Post title:string content:text published:bool` |
| `model <name> [attr:type]` | CQL model with its migration | `azu generate model User name:string email:string age:int32` |
| `endpoint <name> [actions]` | Endpoints for the actions (index show new create edit update destroy) | `azu generate endpoint Users index show` |
| `service <name> [method:return_type]` | Service class for business logic | `azu generate service UserService create:User update:User` |
| `request <name> [attr:type]` (contract) | Request contract (Azu::Request) | `azu generate request UserRequest name:string email:string` |
| `response <name> [attr:type]` | Response class for API endpoints | `azu generate response UserResponse name:string email:string` |
| `page <name> [attr:type]` | Page response (web) or JSON response (api) with its template | `azu generate page UserProfile name:string email:string` |
| `template <name> [attr:type]` | Jinja template file | `azu generate template UserProfile name:string email:string` |
| `api_resource <name> [attr:type]` (api-resource) | Complete REST API resource | `azu generate api_resource Post title:string content:text` |
| `migration <name> [attr:type]` | Database migration (create_<table>, add_<columns>_to_<table>, ...) | `azu generate migration AddAgeToUsers age:int32` |
| `data:migration <name>` (data_migration) | Data migration for transforming rows | `azu generate data:migration AddDefaultRolesToUsers` |
| `seed <name> [--env ENV]` | Seed file | `azu generate seed Users --env development` |
| `component <name> [attr:type]` | Static markup component | `azu generate component UserCard name:string email:string` |
| `spark <name> [attr:type] [--page]` (spark:component) | Typed Spark live component; --page adds a runnable demo | `azu generate spark Counter count:int32 --page` |
| `spark:scaffold <name> [attr:type]` | Live database CRUD (the same as scaffold --spark) | `azu generate spark:scaffold Product name:string price_cents:int32` |
| `channel <name>` | WebSocket channel served at /<name> | `azu generate channel Chat` |
| `middleware <name> [--type authentication\|authorization\|logging\|cors\|rate_limiting\|custom]` | HTTP handler; the security types deny until configured | `azu generate middleware ApiGuard --type authentication` |
| `validator <name> [--record RECORD]` | Custom validator class | `azu generate validator EmailValidator --record User` |
| `mailer <name> [emails]` | Azu::Mailer with a method and Jinja templates per email | `azu generate mailer User welcome password_reset` |
| `mailbox <name> [addresses]` | Azu::Mailbox that processes the mail to an address, with its route (after azu mailbox:install) | `azu generate mailbox Support support@example.com` |
| `feature <name> [--percentage N]` | Feature flag defined in src/initializers/features.cr | `azu generate feature new_checkout --percentage 10` |
| `policy <name> [questions] [--owner COLUMN]` | Azu::Policy: who may do what with one record; no until a rule is written | `azu generate policy Post update destroy --owner user_id` |
| `mcp_tool <name> [argument:type] [--read-only]` (mcp-tool) | Endpoint AI agents call as an MCP tool, behind a token | `azu generate mcp_tool SearchPosts query:string --read-only` |
| `agents` | Page where a signed-in person creates and revokes their AI agents (web projects with auth) | `azu generate agents` |
| `native` | Desktop window for macOS and Linux (azu/native; web projects): azu dev --native, azu native:build | `azu generate native` |
| `ai <name> [field:type]` | Question to a model with a checked answer (azu/ai) | `azu generate ai TicketTriage severity:int32 summary:string` |
| `run <name> [step] [step:approval]` | Durable run of several steps that can wait for a person (azu/runs) | `azu generate run Refund prepare confirm:approval issue` |
| `task <name> [argument]` | Task of the app, run with azu task or from the dashboard (src/tasks) | `azu generate task users:seed count` |
| `job <name> [param:type]` | JoobQ background job | `azu generate job EmailNotification user_id:int32 template:string` |
| `joobq [--redis URL] [--queue NAME] [--workers N] [--no-example]` | JoobQ setup: initializer, configuration, worker | `azu generate joobq` |
| `auth [--strategy session] [--social PROVIDERS]` (authentication) | Sign up, sign in, sign out and a protected page (web projects) | `azu generate auth` |
| `client [--output PATH] [--check]` | TypeScript client of the app's endpoints, in one file (frontend/api/client.ts) | `azu generate client` |
| `validate` | Check the Jinja templates of the project; writes nothing | `azu generate validate` |

Field types: `string`, `text`, `int32`, `integer`, `int64`, `float32`, `float64`, `float`, `bool`, `boolean`, `time`, `datetime`, `date`, `json`, `uuid`, `email`, `url`, `references`, `belongs_to`, `attachment`, `attachments`.

## Database

### `azu db:create [options]`

Create the database for the current environment

| Option | Description |
| --- | --- |
| `-e NAME, --env NAME` | Environment (default: CRYSTAL_ENV, else development) |
| `-f, --force` | Drop and create again when the database exists |
| `-y, --yes` | Same as --force |
| `-d NAME, --database NAME` | Database name (default: from DATABASE_URL, else <project>_<env>) |

### `azu db:drop [options]`

Drop the database for the current environment

| Option | Description |
| --- | --- |
| `-e NAME, --env NAME` | Environment (default: CRYSTAL_ENV, else development) |
| `-f, --force` | Do not ask for confirmation |
| `-y, --yes` | Same as --force |
| `-d NAME, --database NAME` | Database name (default: from DATABASE_URL, else <project>_<env>) |

### `azu db:migrate [options]`

Run pending database migrations

| Option | Description |
| --- | --- |
| `-e NAME, --env NAME` | Environment (default: CRYSTAL_ENV, else development) |
| `-v VERSION, --version VERSION` | Migrate up to this version |
| `-s N, --steps N` | Apply only the next N migrations |
| `--verbose` | Show the database and each step |
| `--dry-run` | Show what would run; change nothing |
| `--test-rollback` | Prove each migration reverses, on a new database dropped afterwards; yours is not touched |
| `--skip-validation` | Do not check the migration files first |

### `azu db:rollback [options]`

Rollback the last migration(s)

| Option | Description |
| --- | --- |
| `-e NAME, --env NAME` | Environment (default: CRYSTAL_ENV, else development) |
| `-s N, --steps N` | Roll back N migrations (default: 1) |
| `-v VERSION, --version VERSION` | Roll back to this version, which stays applied |
| `--verbose` | Show the database and each step |
| `--dry-run` | Show what would run; change nothing |
| `-f, --force` | Do not ask for confirmation |
| `-y, --yes` | Same as --force |

### `azu db:seed [options]`

seed the database with initial data

| Option | Description |
| --- | --- |
| `-e NAME, --env NAME` | Environment (default: CRYSTAL_ENV, else development) |
| `-f FILE, --file FILE` | Run this seed file only |
| `--verbose` | Show the database and each step |
| `--force` | Run seeds that already ran |
| `--list` | List the seed files |
| `--status` | Show which seeds ran |
| `--only NAMES` | Run only these seeds (comma separated) |

### `azu db:reset [options]`

reset database (drop, create, migrate)

| Option | Description |
| --- | --- |
| `-e NAME, --env NAME` | Environment (default: CRYSTAL_ENV, else development) |
| `-f, --force` | Do not ask for confirmation |
| `-y, --yes` | Same as --force |
| `--seed` | Seed after migrating (default) |
| `--no-seed` | Do not seed |

### `azu db:status [options]`

Show migration status

| Option | Description |
| --- | --- |
| `-e NAME, --env NAME` | Environment (default: CRYSTAL_ENV, else development) |

### `azu db:setup [options]`

setup database (create, migrate, seed)

| Option | Description |
| --- | --- |
| `-e NAME, --env NAME` | Environment (default: CRYSTAL_ENV, else development) |
| `--seed` | Seed after migrating |
| `--no-seed` | Do not seed (default) |

### `azu db:schema:load [options]`

Load schema from file

| Option | Description |
| --- | --- |
| `-e NAME, --env NAME` | Environment (default: CRYSTAL_ENV, else development) |
| `-f FILE, --file FILE` | Schema file (default: src/db/schema.cr) |
| `--force` | Drop the schema's tables, with their rows, and create them again (asks first) |
| `-y, --yes` | With --force: do not ask for confirmation |

### `azu db:data:migrate [options]`

Run pending data migrations

| Option | Description |
| --- | --- |
| `-e NAME, --env NAME` | Environment (default: CRYSTAL_ENV, else development) |
| `-v VERSION, --version VERSION` | Run up to this version |
| `-s N, --steps N` | Run only the next N data migrations |
| `--verbose` | Show the database and each step |
| `--dry-run` | Show what would run; change nothing |

### `azu db:migrations:verify [options]`

Verify all migrations can be applied and rolled back

| Option | Description |
| --- | --- |
| `-e NAME, --env NAME` | Environment (default: CRYSTAL_ENV, else development) |
| `--no-rollback` | Do not test that each migration rolls back (on a new database, dropped afterwards) |
| `--verbose` | Show the database and each step |

### `azu db:validate [options]`

Validate database configuration and connectivity

| Option | Description |
| --- | --- |
| `-e NAME, --env NAME` | Environment (default: CRYSTAL_ENV, else development) |
| `--no-connection` | Skip the connection check |
| `--no-permissions` | Skip the permissions check |
| `--no-migrations` | Skip the migration checks |

## Jobs (JoobQ)

### `azu joobq [options]`

Manage JoobQ queues, workflow executions and dead letters

| Option | Description |
| --- | --- |
| `--boot PATH` | The file that configures JoobQ (default: src/initializers/joobq.cr) |

### `azu jobs:worker [options]`

Start job workers to process queued jobs

| Option | Description |
| --- | --- |
| `--redis URL` | Redis URL override (prefer REDIS_URL for credentials) |
| `--boot FILE` | Application boot file; must not start a server |
| `-e NAME, --env NAME` | Configuration environment |
| `-v, --verbose` | Show diagnostics |
| `-w N, --workers N` | Workers per queue (1..1000); otherwise preserve configuration |
| `-q LIST, --queues LIST` | Comma-separated queue selection; otherwise all configured queues |
| `-d, --daemon` | Unsupported: use a service supervisor |
| `--release` | Compile an optimized worker |
| `--api` | Enable management API; requires JoobQ tokens |
| `--shutdown-timeout SECONDS` | Graceful drain timeout (1..3600, default 25) |

### `azu jobs:status [options]`

Show job queue status and statistics

| Option | Description |
| --- | --- |
| `--redis URL` | Redis URL override (prefer REDIS_URL for credentials) |
| `--boot FILE` | Application boot file; must not start a server |
| `-e NAME, --env NAME` | Configuration environment |
| `-v, --verbose` | Show diagnostics |
| `-q NAME, --queue NAME` | Queue name (default: default) |

### `azu jobs:clear [options]`

clear waiting jobs or DLQ entries; preserve active jobs

| Option | Description |
| --- | --- |
| `--redis URL` | Redis URL override (prefer REDIS_URL for credentials) |
| `--boot FILE` | Application boot file; must not start a server |
| `-e NAME, --env NAME` | Configuration environment |
| `-v, --verbose` | Show diagnostics |
| `-q NAME, --queue NAME` | Queue name (default: default) |
| `-f, --force` | Confirm mutation without prompting |
| `--dry-run` | Preview without modifying jobs |
| `--all` | All configured queues |
| `--failed` | Purge DLQ entries instead of waiting jobs |

### `azu jobs:retry [options]`

retry failed jobs through atomic JoobQ DLQ redrive

| Option | Description |
| --- | --- |
| `--redis URL` | Redis URL override (prefer REDIS_URL for credentials) |
| `--boot FILE` | Application boot file; must not start a server |
| `-e NAME, --env NAME` | Configuration environment |
| `-v, --verbose` | Show diagnostics |
| `-q NAME, --queue NAME` | Queue name (default: default) |
| `-f, --force` | Confirm mutation without prompting |
| `--dry-run` | Preview without modifying jobs |
| `--all` | Retry selected queue's DLQ (maximum 1000) |
| `-l N, --limit N` | Maximum jobs (1..1000, default 1) |

### `azu jobs:ui [options]`

Start JoobQUI web interface

| Option | Description |
| --- | --- |
| `--redis URL` | Redis URL override (prefer REDIS_URL for credentials) |
| `--boot FILE` | Application boot file; must not start a server |
| `-e NAME, --env NAME` | Configuration environment |
| `-v, --verbose` | Show diagnostics |
| `-p PORT, --port PORT` | HTTP port |
| `-h HOST, --host HOST` | Bind address |
| `--path DIRECTORY` | JoobQUI checkout with installed dependencies |

### `azu jobs:pause [options]`

Pause claims for a queue across workers

| Option | Description |
| --- | --- |
| `--redis URL` | Redis URL override (prefer REDIS_URL for credentials) |
| `--boot FILE` | Application boot file; must not start a server |
| `-e NAME, --env NAME` | Configuration environment |
| `-v, --verbose` | Show diagnostics |
| `-q NAME, --queue NAME` | Queue name (default: default) |
| `-f, --force` | Confirm mutation without prompting |
| `--dry-run` | Preview without modifying jobs |

### `azu jobs:resume [options]`

Resume claims for a paused queue

| Option | Description |
| --- | --- |
| `--redis URL` | Redis URL override (prefer REDIS_URL for credentials) |
| `--boot FILE` | Application boot file; must not start a server |
| `-e NAME, --env NAME` | Configuration environment |
| `-v, --verbose` | Show diagnostics |
| `-q NAME, --queue NAME` | Queue name (default: default) |
| `-f, --force` | Confirm mutation without prompting |
| `--dry-run` | Preview without modifying jobs |

### `azu jobs:dlq [options]`

List DLQ job identifiers without exposing payloads

| Option | Description |
| --- | --- |
| `--redis URL` | Redis URL override (prefer REDIS_URL for credentials) |
| `--boot FILE` | Application boot file; must not start a server |
| `-e NAME, --env NAME` | Configuration environment |
| `-v, --verbose` | Show diagnostics |
| `-q NAME, --queue NAME` | Queue name (default: default) |
| `--limit N` | Page size (1..1000) |
| `--offset N` | Zero-based offset |

## Sessions

### `azu session:setup [options]`

Setup session management for the application

| Option | Description |
| --- | --- |
| `-b TYPE, --backend TYPE` | cookie (default), redis or memory |
| `-f, --force` | Replace an existing src/initializers/session.cr |
| `-y, --yes` | Same as --force |

```bash
azu session:setup
azu session:setup --backend redis
```

### `azu session:clear [options]`

Clear all application sessions

| Option | Description |
| --- | --- |
| `-b TYPE, --backend TYPE` | cookie, redis or memory (default: read from the session initializer) |
| `-f, --force` | Do not ask first |
| `-y, --yes` | Same as --force |

## OpenAPI

### `azu openapi:generate <spec_path> [options]`

Generate code from OpenAPI specification

| Option | Description |
| --- | --- |
| `--spec PATH` | The OpenAPI specification (same as the argument) |
| `--force` | Overwrite existing files |
| `--models-only` | Generate only models, from the component schemas |
| `--endpoints-only` | Generate only endpoints, requests and responses, from the paths |

```bash
azu openapi:generate openapi.yaml
azu openapi:generate api-spec.json --force
azu openapi:generate openapi.yaml --models-only
```

### `azu openapi:export [options]`

Export the OpenAPI document of the application

| Option | Description |
| --- | --- |
| `--output PATH` | Output file (default: openapi.yaml) |
| `--format FORMAT` | yaml or json (default: from the file extension, else yaml) |
| `--project NAME` | API title (default: the shard name) |
| `--version VERSION` | API version (default: 1.0.0) |

```bash
azu openapi:export
azu openapi:export --output docs/openapi.json
azu openapi:export --project "Blog API" --version 2.0.0
```

## Scripts and agents

### `azu mcp [setup [CONFIG] | serve | check | approve PLAN | approve-remote | bridge] [azu-mcp options]`

Configure or run the native Azu Toolkit MCP server

```bash
azu mcp setup
azu mcp serve --config ~/.config/azu-mcp/config.yml
azu mcp check --config CONFIG
```

### `azu commands [options]`

List every command with its options (--json: for scripts and agents)

| Option | Description |
| --- | --- |
| `--format FORMAT` | text (default), markdown (the block of CLI_REFERENCE.md) or man (docs/man/azu.1) |

```bash
azu commands
azu commands --json
azu commands --format man > docs/man/azu.1
```

### `azu context [options]`

Describe the project: versions, database, models, routes, jobs, environment names

```bash
azu context
azu context --json
```

### `azu agents:init [options]`

Write AGENTS.md and CLAUDE.md so AI agents know how to work in this project

| Option | Description |
| --- | --- |
| `--mcp` | Also write .mcp.json, which registers the Azu MCP server (azu-mcp) |
| `--dry-run` | Show which files it would write; write nothing |
| `-f, --force` | Replace files that exist |

```bash
azu agents:init
azu agents:init --mcp
azu agents:init --dry-run
```

## Other

### `azu version [options]`

Show Azu CLI version information

### `azu help [command]`

Show help information for Azu CLI

```bash
azu help
azu help generate
azu commands --json
```

### `azu update [options]`

Update the Azu CLI to its latest release

| Option | Description |
| --- | --- |
| `--check` | Say whether a newer release exists, and change nothing |
| `--version VERSION` | Install this release, newer or older (0.1.90) |
| `--source` | Build the release from source, even if it has a binary for this system |
| `--force` | Install the release again when it is the installed one |

```bash
azu update
azu update --check
azu update --version 0.1.90
sudo azu update
```

### `azu contracts:accept [options]`

Pin the app's contracts, validate rules and OpenAPI document in azu.contracts.lock

| Option | Description |
| --- | --- |
| `--dry-run` | Show the changes, write nothing |
| `--yes` | Write without asking |

```bash
azu contracts:accept --dry-run
azu contracts:accept
azu contracts:accept --yes --json
```

### `azu approve [--revoke [APP]] [options]`

Approve that somebody looks at a production dashboard, with your SSH key, at a terminal

| Option | Description |
| --- | --- |
| `--minutes N` | Approve a shorter time than was asked for |
| `--setup` | The first time: shows the line with your name and key for the app's configuration |
| `--as NAME` | Your name in the app's list (remembered) |
| `--key PATH` | Your Ed25519 SSH key (remembered; default: ~/.ssh/id_ed25519_sk or id_ed25519) |
| `--request FILE` | Read the request (with --revoke: the approval) from a file instead of asking for it |
| `--revoke` | Take an approval back, on the instance that APP, --ssh or --url reaches |
| `--ssh TARGET` | With --revoke: the SSH host of the app |
| `--url URL` | With --revoke, in place of --ssh: the listener behind a VPN or a port-forward |
| `--remote-port PORT` | With --revoke: the port of the listener on the host (default: 7070) |

```bash
azu approve --setup
azu approve
azu approve --minutes 30
azu approve --revoke azu-production
```

### `azu runs:list [options]`

List the app's durable runs (azu/runs), newest first

| Option | Description |
| --- | --- |
| `--status STATE` | Only runs in this state: pending, running, completed, failed, terminated, cancelled, timed_out, continued_as_new |
| `--limit N` | How many runs (1-500, default 20) |

```bash
azu runs:list
azu runs:list --status running --json
```

### `azu runs:show <run-id> [options]`

Show one durable run: its steps, attempts, errors and the approval it waits on

```bash
azu runs:show 3f2c...
azu runs:show 3f2c... --json
```

### `azu runs:cancel <run-id> [options]`

Cancel a durable run (steps not started never run)

| Option | Description |
| --- | --- |
| `--reason TEXT` | Why, recorded on the run |
| `--yes` | Cancel without asking |
| `--dry-run` | Show the run, cancel nothing |

```bash
azu runs:cancel 3f2c... --dry-run
azu runs:cancel 3f2c... --reason "wrong branch"
```

### `azu runs:approve <run-id> <step> [options]`

Approve (or decline) the approval step a durable run waits on, at a terminal

| Option | Description |
| --- | --- |
| `--decline` | Decline: the run fails |
| `--note TEXT` | A note recorded with the decision |

```bash
azu runs:approve 3f2c... ship
azu runs:approve 3f2c... ship --decline --note "not today"
```

### `azu task [name] [arguments] [options]`

List the app's tasks (src/tasks), or run one

```bash
azu task
azu task users:seed 10
azu task users:seed count=10
azu task --json
```

### `azu mail:preview [preview] [options]`

List the app's mail previews (azu/mail), or build one

| Option | Description |
| --- | --- |
| `--part PART` | The body to show: text or html (default: text when the mail has one) |
| `--output FILE` | Write the body to FILE, replacing it |

```bash
azu mail:preview
azu mail:preview 'UserMailer#welcome'
azu mail:preview 'UserMailer#welcome' --part html --output welcome.html
```

### `azu storage:install [options]`

Add file storage (azu/storage) to the project: tables, initializer, settings

| Option | Description |
| --- | --- |
| `-f, --force` | Replace the initializer when it exists |
| `--with MODULES` | Also load variants,previews,analysis (comma-separated), and install their programs in the Dockerfile |

```bash
azu storage:install
azu storage:install --with variants,previews
azu generate scaffold Post title:string cover:attachment photos:attachments
```

### `azu storage:status [options]`

Show where uploaded files are kept, how many, and how many no record has

```bash
azu storage:status
azu storage:status --json
```

### `azu storage:purge [options]`

Delete uploaded files that no record has

| Option | Description |
| --- | --- |
| `--older-than HOURS` | Only files kept longer than this (default: 48) |
| `--yes` | Delete without asking |
| `--dry-run` | Count the files, delete nothing |

```bash
azu storage:purge --dry-run
azu storage:purge --older-than 168 --yes
```

### `azu mailbox:install [options]`

Add inbound mail (azu/mailbox) to the project: tables, initializer, routes, settings

| Option | Description |
| --- | --- |
| `-f, --force` | Replace the initializer when it exists; the routes stay |

```bash
azu mailbox:install
azu generate mailbox Support support@example.com
```

### `azu mailbox:routes [options]`

List which mailbox takes which mail, in order

```bash
azu mailbox:routes
azu mailbox:routes --json
```

### `azu mailbox:list [options]`

Count the mails the app received and list the newest

```bash
azu mailbox:list
azu mailbox:list --json
```

### `azu mailbox:deliver <file.eml>`

Give the app a mail from a file and have its mailbox process it now

| Option | Description |
| --- | --- |
| `--to ADDRESS` | The address it was sent to (default: the ones in its headers) |
| `--yes` | Do not ask when the app really sends mail or runs in production |

```bash
azu mailbox:deliver mail.eml
azu mailbox:deliver mail.eml --to support@example.com --json
```

### `azu mailbox:incinerate [options]`

Delete received mails that are finished and old

| Option | Description |
| --- | --- |
| `--older-than DAYS` | Only mails that came before this (default: the app's config.mailbox.keep_for, 30 days) |
| `--yes` | Delete without asking |
| `--dry-run` | Count the mails, delete nothing |

```bash
azu mailbox:incinerate --dry-run
azu mailbox:incinerate --older-than 7 --yes
```

### `azu native:build [options]`

Build the desktop app's installer for this system

| Option | Description |
| --- | --- |
| `--bundles LIST` | What to make, separated by commas: deb, appimage, rpm on Linux [default: deb]; app, dmg on macOS [default: both] |
| `--fast` | Do not optimize the server: a quick build to try the installer with |

```bash
azu native:build
azu native:build --bundles deb,appimage
azu native:build --fast --json
```

### `azu verify [options]`

Check that the project is done: format, compile, contracts, models, verified types, lint and specs, in one run

| Option | Description |
| --- | --- |
| `--skip STEP` | Leave out a step: format, compile, contracts, models, verified, lint, specs (repeat it, or separate them with commas) |

```bash
azu verify
azu verify --json
azu verify --skip specs
```

### `azu completion [bash|zsh|fish]`

Print a shell completion script (bash, zsh, fish)

| Option | Description |
| --- | --- |
| `-s SHELL, --shell SHELL` | bash, zsh or fish (default: from $SHELL) |

<!-- END GENERATED -->

## Common Workflows

### New Project

```bash
azu new my_app            # SQLite by default: no database server needed
cd my_app
azu db:setup
azu serve
```

### Add a Feature

```bash
azu generate scaffold Product name:string price:float64
azu db:migrate
```

### Ship It

```bash
azu new my_app --docker
cd my_app
docker build -t my_app .
docker run -p 4000:4000 -e CSRF_SECRET=$(openssl rand -hex 32) my_app
```

## Environment Variables

The CLI reads `DATABASE_URL`, `CRYSTAL_ENV` (and `AZU_ENV` in some commands), `REDIS_URL`, `JOOBQ_REDIS_URL`; for
its output `AZU_UI` (`rich`, `plain`, `json`), `NO_COLOR`, `FORCE_COLOR`, `CI`, `AZU_REDUCED_MOTION=1` (no spinners)
and `AZU_AMBIGUOUS_WIDE=1` (ASCII glyphs); `XDG_STATE_HOME` for the undo records. A
generated app reads `PORT`, `HOST` (the generated `.env` leaves it unset, so azu binds `127.0.0.1` in development and `0.0.0.0` elsewhere; `.env.example` has it commented; the production `Dockerfile` sets `0.0.0.0`; in a development container pass `-e HOST=0.0.0.0`), `DATABASE_URL`, `CSRF_SECRET` and, with authentication, `SESSION_SECRET`;
in production (`CRYSTAL_ENV=production`) it refuses to boot without the secrets.

---

For detailed documentation, see [docs/](docs/).
