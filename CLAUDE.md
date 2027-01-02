# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

**Azu CLI** is a feature-complete, production-ready command-line interface for the Azu Toolkit - a Rails-like framework for Crystal that provides database management, code generation, hot reloading, and comprehensive development tools.

- **Language**: Crystal 1.22.1 or newer, one floor for the CLI and the generated projects (`crystal: '>= 1.22.1'` in `shard.yml` and the project template; azu 0.5.124+ needs it). CI tests 1.22.1, the floor, and the latest release; the repository and the generated projects are pinned to 1.22.3
- **CLI Framework**: its own (`CLI#registry`, `Commands::Base` with `OptionParser`); no command-line framework is used
- **Target Frameworks**:
  - Azu Web Framework (https://github.com/azutoolkit/azu)
  - CQL ORM (https://github.com/azutoolkit/cql)
  - JoobQ (https://github.com/azutoolkit/joobq)

## Common Commands

### Development

```bash
# Install dependencies
shards install

# Build the CLI
shards build --production

# Run the CLI directly during development
crystal run src/azu_cli.cr -- [command] [args]

# Install locally for testing
make install
```

### Testing

```bash
# Run all tests
crystal spec

# Run specific test file
crystal spec spec/azu_cli/integration/joobq_generator_spec.cr

# Run tests in watch mode (using azu test command in a generated project)
azu test --watch
```

### Building

```bash
# Build via Makefile (recommended)
make build

# Build manually
crystal build -o bin/azu src/azu_cli.cr -p --no-debug
```

### Installation

```bash
# Install globally (may require sudo)
make install

# Install man page
make install-man

# Uninstall
make uninstall

# What CI checks: format, ameba and docs, the specs, the end-to-end gates
# (ameba ~> 1.7.0 on src/; .ameba.yml excludes, per rule, the files that broke it when it was added: shrink it,
# do not add to it)
make lint
make spec
make e2e
```

## Architecture Overview

### Core Components

1. **CLI Framework (src/azu_cli/cli.cr)**

   - A registry of command classes (`CLI#registry`); each command parses its own options (`Commands::Base`)
   - Middleware system for logging, error handling, and configuration
   - Plugin architecture for extensibility
   - Command registration happens in `CLI#setup_commands`

2. **Commands (src/azu_cli/commands/)**

   - All commands inherit from `Commands::Base`
   - Base class provides argument parsing, error handling, and validation
   - Command execution returns `Commands::Result` with success/error state
   - Database commands in `commands/db/`
   - Job queue commands in `commands/jobs/`

3. **Generators (src/azu_cli/generators/)** (Teeplate renders `rendered_file_entries` and never calls a `filter`: `Project` overrides it to give a cli project only `CLI_FILES` and to skip the delivery files)

   - Use Teeplate for file tree generation
   - Each generator inherits from `Teeplate::FileTree`
   - Template files use ECR (Embedded Crystal) in `templates/` directory
   - Generators support:
     - Models (CQL ORM)
     - Endpoints (HTTP handlers)
     - Services (business logic)
     - Scaffolds (complete CRUD)
     - Authentication (session cookie, web projects)
     - Jobs (JoobQ background jobs)
     - Mailers (`Generate::Mailer`, a plain class, not Teeplate: `Azu::Mailer` + Jinja templates per email + a spec, a preview when azu has `Mail::Preview`, shared layouts + `src/initializers/mail.cr`; `azu mail:preview` is `mail/mail.cr`, a script in the project like `runs/runs.cr`) and feature flags (`Generate::Feature`, a line in `src/initializers/features.cr`). Both need an azu with `azu/mail` / `azu/features`: `Commands::Generate` refuses when `lib/azu` lacks the module and says to raise the requirement (`AZU_UPDATE_HINT`). A new project's azu has both: `scripts/check_generators.sh` runs both generators in a project as generated and fails when its azu lacks a module (`CHECK_AZU_BRANCH=<ref>` pins the project's azu; only then the refusal is what it checks)
     - Uploaded files: `azu storage:install` (`Generate::Storage`, an `AppFiles`: migration, `src/initializers/storage.cr`, settings, the Dockerfile's volume) and the field types `attachment`/`attachments` (`Field#attachment?`: no column, so `Field.columns` drops them; `Resource#attachments` is what the templates read). A multipart form names its method in the address (`?_method=patch`): azu reads a `_method` field of urlencoded bodies only. `storage:status` and `storage:purge` (`storage/storage.cr`) are a script in the project and need azu 1.33.0 (`Storage.reports?`). `scaffold --direct-uploads` (`Generate::DirectUploads`, `Resource#direct?`) adds one `POST /direct_uploads` for the app, behind `Authentication` when the project has it; `storage:install --with` loads the modules of `AzuCLI::Storage::MODULES`, which also says which programs `azu doctor` looks for and the Dockerfile installs
     - Inbound mail: `azu mailbox:install` (`Generate::MailboxInstall`, an `AppFiles`; again with `--force` once the project has JoobQ) and `generate mailbox` (`Generate::Mailbox`), which adds its line to `src/mailboxes/routes.cr`, above `route :all`. The routes are not in the initializer: `azu db:migrate` loads that one without the app's classes. The sweep is in `src/worker.cr`: JoobQ's `every` starts at once in every process that loads it. The generated spec support uses azu's undocumented `InboundEmail.new` and `Router#find?`: `scripts/check_generators.sh` compiles and runs it. The other `mailbox:*` commands are `mailbox/mailbox.cr`, a script in the project; `deliver` takes the routes away while it keeps the mail, since azu queues a new mail only when the app has routes: so no worker races it
     - For AI agents and models (`commands/generate/agentic.cr`): `Generate::Policy`, `AI`, `Run`, `McpTool`, plain classes on `Generate::AppFiles`. `Generate::AppWiring` (`generators/app_wiring.cr`) makes their edits to files the project has (requires, handlers, worker, `.env`): only at a line `azu new` wrote, and once; without that line the file is left alone and `advice` says what to add. The agent's token goes to `.env` and is never printed; what a person has to know is said with `note`, which also reaches the preview and `--json` (`GeneratePlan#notes`)
     - `Generate::Agents` (`generators/agents.cr`, templates `templates/agents_page/`): a person's own agents in a table. It replaces `src/initializers/agents.cr` only when `McpTool.generated_initializer?` knows its text (after rewording `initializer_source`, teach it the old text), else writes `agents_table.cr` beside it; `Agents.installed?` decides whether `McpTool` writes specs with `SpecAgent::TOKEN`. `azu new --type agentic` is `Generate::Agentic` (`generators/agentic.cr`): the web project, then `Auth`, `Agents`, `Run.install` and the refunds of `templates/agentic/`; `New#base_type` is what the other generators get. `TemplateFiles` is an `AppFiles` whose files are ECR templates. `scripts/e2e_agentic_app.py` drives it all with a real server and worker (`KEEP_TMP=1`, then `E2E_REUSE=<dir>` repeats the requests without compiling)
     - Tasks (`Generate::Task`, an `AppFiles`; `azu task` is `commands/task.cr`, a scratch script around azu's `Azu::AppTasks.main`): need azu 1.38.0 (`src/azu/app_tasks.cr`). The app file requires `./tasks/**` last; a project whose `src/tasks` holds Topia tasks gets advice, not that line
     - TypeScript client (`commands/generate/client.cr`, `typescript/`): the only generator that does not run in the shadow copy. It compiles the app once for its OpenAPI document (`OpenAPI::Export.loader`, the seam for specs) and hands `GeneratePlan.of` its one file. `--check` compares with that file, so it holds no version and no date. `typescript/runtime.ts` is compiled into the CLI; `check_client` in `scripts/e2e_generated_app.sh api` compiles the client with `tsc --strict` and uses it (`scripts/e2e_client.ts`)
     - Channels (WebSocket)
     - Migrations

4. **Templates (src/azu_cli/templates/)**

   - `project/` - New project scaffolding (`AGENTS.md` is not here: `AgentFiles` writes it from `templates/agents/AGENTS.md.ecr`, which also points at `lib/<shard>/docs`)
   - `scaffold/` - CRUD component generation
   - `auth/` - Authentication system
   - `joobq/` - Background job infrastructure
   - All use `.ecr` extension for template files
   - Variables interpolated using `<%= @variable %>` syntax

5. **Middleware (src/azu_cli/middleware/)**

   - Logging middleware for command execution
   - Error handler for consistent error reporting
   - Configuration middleware for environment setup
   - Executed before/after each command via `CLI#execute_command`

6. **Plugins (src/azu_cli/plugins/)**
   - Internal hook system (`Plugins::Base`: `on_load`, `before_command`, `after_command`, `on_error`)
   - Built-in plugin: GeneratorPlugin; there is no `azu plugin` command and
     no external plugin installation

### Key Design Patterns

**Command Pattern**: Each CLI command is a class with `execute` method returning `Result`

**Template Pattern**: Generators use Teeplate with ECR templates for code generation

**Middleware Pipeline**: Commands pass through middleware chain for logging, config, error handling

**Plugin System**: Extensibility through plugin hooks at CLI lifecycle events

**Type Safety**: Crystal's type system enforced throughout - explicit type annotations for public APIs

### Where the large commands live

A command that outgrew one file reopens its class in a directory of the same name, required from the end of the main
file: `commands/generate.cr` (options, input checks, routing) with `generate/runners.cr` (one method per generator
type) and `generate/scaffold.cr`; `commands/new.cr` with `new/prompts.cr` and `new/generation.cr`;
`commands/database.cr` (connection) with `database/scripts.cr` (the scripts run in the project);
`dev_server/hud.cr` (state, keys, layout) with `hud/console_panel.cr`, `hud/commands_panel.cr` and `hud/cards.cr`.
File polling is `dev_server/watcher.cr`: `Watcher` for `azu dev`, `GlobWatcher` (the configured patterns) for
`azu serve` and `azu test --watch`.

### Database Integration (CQL ORM)

- Migrations are `CQL::Migration(<version>)` classes in `src/db/migrations/<version>_<name>.cr`; the version is a
  timestamp, and the migration generator picks an unused one when two are generated in the same second
- `src/db/schema.cr` declares every table (`Azu::CQL.schema`); the model generator registers a created table there once, and
  `azu db:migrate`/`db:rollback` regenerate the whole file from the database (CQL's schema dump under the `Azu::CQL.schema`
  header, `Database.schema_file_header`). A schema file not declared with the bridge is left alone (`auto_sync: false`)
- `db:create`/`db:drop` (and `db:reset`) on PostgreSQL and MySQL compile a script in the project that calls
  `CQL::Database.create`/`.drop` (`database_task_script`; the URL is passed in `AZU_TASK_DATABASE_URL`, never written
  into the script); SQLite is the file, handled by the CLI. CQL refuses `drop` in production unless `CQL_ALLOW_DESTRUCTIVE=1`
- Supports PostgreSQL, MySQL, SQLite (only SQLite runs without a server: the e2e gate uses it)
- Models include `CQL::ActiveRecord::Model(Int64)` and bind to the schema with `db_context`
- Generated projects depend on azu `>= 1.39.1, < 2.0`, cql `>= 1.2.8, < 2.0` (the migrate script sets `MigratorConfig#schema_header`, new in 1.2.1; before 1.2.8 a MySQL database could be migrated only once), session `~> 1.1` and, with jobs, joobq `Generate::JoobQ::VERSION` (`~> 0.9`, the first with the workflows `azu/runs` needs: its Redis keys are under `joobq:v1:`, with one processing list per worker process. `jobs:*` and `integrations/jobs_operator.cr` go through the installed JoobQ's store, the dev dashboard's sampler reads both layouts by key name, and `scripts/check_joobq_adapter.sh` and `scripts/check_jobs_commands.py` check them against a real Redis: change a key name only together with those); the drivers are `pg ~> 0.31.0`, `mysql ~> 0.18.0`, `sqlite3 ~> 0.24.0` (`templates/project/shard.yml.ecr` is the one place; the e2e gates compile against it)

### Code Generation Workflow

1. User runs `azu generate [type] [name] [attributes]`
2. `Commands::Generate` parses arguments and options
3. Appropriate generator instantiated (e.g., `Generate::Model`)
4. Generator initializes with name, attributes, options
5. Teeplate renders ECR templates with instance variables
6. Files written to appropriate directories in project structure

### Error Handling Strategy

- Custom error categories defined in `Config::ErrorCategory`
- Error severity levels: DEBUG, INFO, WARN, ERROR, FATAL
- `Commands::Base#handle_error` provides consistent error formatting
- Debug mode shows full stack traces
- Exit codes: 0 (success), 1 (failure), 2 (invalid usage)

## Project-Specific Conventions

### Naming Conventions

- **Commands**: PascalCase classes (e.g., `Commands::DB::Migrate`)
- **Generators**: PascalCase classes (e.g., `Generate::Model`)
- **Files**: snake_case (e.g., `user_model.cr`)
- **Templates**: snake_case with .ecr extension
- **Template variables**: snake_case instance variables (`@snake_case_name`)

### Directory Structure of Generated Projects

```
project_name/
├── src/
│   ├── models/          # CQL models
│   ├── endpoints/       # HTTP request handlers
│   ├── requests/        # Request validation
│   ├── pages/           # Response pages
│   ├── services/        # Business logic
│   ├── jobs/            # Background jobs
│   ├── channels/        # WebSocket channels
│   ├── middleware/      # HTTP middleware
│   ├── initializers/    # App initialization
│   └── db/
│       ├── migrations/  # Database migrations
│       ├── schema.cr    # Table declarations (generated by azu db:migrate)
│       └── seed.cr      # Seed data
├── public/
│   └── templates/       # Jinja templates
├── spec/                # Tests
└── config/              # Configuration files
```

### Template Variables and Helpers

Common template variables:

- `@name` - Original name (e.g., "User")
- `@snake_case_name` - Underscored (e.g., "user")
- `@resource_plural` - Pluralized (e.g., "users")
- `@table_name` - Database table (e.g., "users")
- `@attributes` - Hash of attribute names to types
- `@timestamps` - Boolean for created_at/updated_at
- `@module_name` - Schema/module context

### Generator Attribute Syntax

When parsing attribute arguments like `name:string email:string:unique age:int32`:

- Format: `name:type[:modifier]`
- Types: `string`, `int32`, `int64`, `float64`, `bool`, `time`, `uuid`
- Modifiers: `unique`, `index`, `required`
- References: `user_id:int64:ref:users` creates foreign key

### CQL ORM Patterns (as the generators emit them)

Model (`src/models/post.cr`):

```crystal
require "cql"

class Post
  include CQL::ActiveRecord::Model(Int64)
  db_context BlogDB, :posts

  property title : String
  property body : String
  property created_at : Time?
  property updated_at : Time?

  def initialize(@title : String, @body : String)
  end
end
```

Migration (`src/db/migrations/<version>_create_posts.cr`; the same table ends up in `src/db/schema.cr`):

```crystal
class CreatePosts < CQL::Migration(20261023111721_i64)
  # `change` runs forward on `azu db:migrate` and is undone, last step first, on `azu db:rollback`.
  def change
    create_table :posts do
      primary :id, Int64, auto_increment: true
      text :title
      text :body
      timestamps
    end
  end
end
```

### Azu Contract Style (as the generators emit it)

- One `Azu::Endpoint(Request, Response)` has ONE response type: a redirecting action returns `Azu::Response::Empty`
  (`redirect to: "/posts/#{record.id}", status: 303`), a rendering one returns its page; never a union
- Requests are `Azu::Request` structs with `getter` fields and `validate`; pages include `Azu::Response` and
  `Azu::Templates::Renderable` and render a Jinja template with `view data: {...}`
- Naming (the scaffold scheme): `Blog::<Plural>::<Action><Layer>`, e.g. `Blog::Posts::CreateEndpoint`,
  `Blog::Posts::CreateRequest`, `Blog::Posts::ShowPage`, `Blog::Posts::CreateService`; files at
  `src/<layer>s/<plural>/<action>_<layer>.cr`, templates at `public/templates/<app>/<plural>/<action>_page.jinja`.
  Channels and authentication follow it: `Blog::Registrations::CreateEndpoint`, `Blog::Sessions::*`, `Blog::Account::ShowEndpoint`
- Web forms carry the CSRF field (`Azu::Handler::CSRF.default` is the instance configured with `CSRF_SECRET`); writes
  answer 303

### JoobQ Integration

- Background job infrastructure setup via `azu generate joobq`
- Jobs inherit from JoobQ job classes
- Configuration in `config/joobq.{environment}.yml`
- Worker process started with `azu jobs:worker`
- Queue monitoring via `azu jobs:status` or `azu jobs:ui`

## Important Implementation Details

### Command Argument Parsing

`Commands::Base#parse_args` reads the arguments against the options the command declares in `options(parser)`
(an `OptionParser`): what is not an option is in `positional`, the arguments as given in `get_args`, and what was
wrong with them is answered by `preflight`

### Template Rendering with Teeplate

Generators extend `Teeplate::FileTree`:

1. Set `directory` to template source path
2. Define instance variables matching template placeholders
3. Call `super` or let Teeplate auto-render on initialization
4. Files rendered to current directory or specified output

### Migration System

- Versions are timestamps (e.g. `20261023111721`); files are `src/db/migrations/{version}_{name}.cr`
- A second `create_*` migration whose class name exists is refused
- Rollback uses `--steps N` to roll back N migrations
- Status shows pending vs. executed migrations

### OpenAPI Integration

- Can generate OpenAPI specs from code: `azu openapi:export`
- Can generate code from OpenAPI specs: `azu openapi:generate`
- Analyzers extract models, endpoints, requests, responses
- Supports JSON and YAML formats

## Testing Approach

- Uses Crystal's built-in spec framework (`require "spec"`), nothing else
- Integration tests in `spec/azu_cli/integration/`
- Test helpers in `spec/support/`
- Fixtures in `spec/fixtures/`
- Mock file operations when testing generators
- Test both success and error paths

## Working with This Codebase

### Adding a New Command

1. Create file in `src/azu_cli/commands/` (or subdirectory)
2. Inherit from `Commands::Base`
3. Implement `execute : Result` method
4. Register in `CLI#setup_commands`
5. Declare the options in `options(parser)`; add `usage_arguments`, `help_notes` and `examples` for the generated help

### Adding a New Generator

1. Create file in `src/azu_cli/generators/`
2. Inherit from `Teeplate::FileTree`
3. Set `directory` pointing to templates
4. Define instance variables for template interpolation
5. Create ECR templates in `src/azu_cli/templates/`
6. Add a `GeneratorSpec` to `GeneratorCatalog::SPECS` and a branch in `Commands::Generate#execute`

### Modifying Templates

- Templates use ECR: `<%= expression %>` for output, `<% code %>` for logic
- Access generator instance variables: `<%= @name %>`
- Use helpers from generator class: `<%= snake_case_name %>`
- Test by running generator and verifying output

### Debugging

- Enable debug mode: Set `Config.instance.debug_mode = true`
- Use `Logger.debug` for debug messages (only shown in debug mode)
- Use `pp` macro for inspecting values during development
- Stack traces shown in debug mode on errors

## The command contract (people, scripts and agents)

- A command declares its options once: `declares_options?` true and `options(parser)` (`Commands::Base`). The base adds
  `--help` (generated from the declaration plus `help_notes` and `examples`; never runs the command), `--ui` and `--json`.
  An unknown option or a refused value is exit code 2 (`preflight`). Every command does this: there is no hand
  parser left, and `spec/azu_cli/commands/contract_spec.cr` runs the same three checks on each registered command.
  A generator is described once in `GeneratorCatalog::SPECS` (`commands/generator_catalog.cr`): the help,
  `azu commands`, completion and the plugin's check read it; `Generate#execute` still routes by a `case`
- stdout is the command's data, written to `stdout` (the property), never with a bare `puts`; log lines go to stderr on a
  pipe and with `--json`. `--json` prints exactly one document: the command's own when `native_json?`, else the CLI's
  envelope `{ok, command, exit_code, message, output, error}` (`CLI#json_document`). A command that streams or needs a
  terminal sets `supports_json?` false
- Never read an answer from stdin without a terminal: use `confirmation(question, assumed)` (exit 2 without `--yes`)
- `azu commands` (`Commands::Catalog`) is generated from the registry and the declarations; `azu context`
  (`ProjectContext`) reads the project's files only and prints names of variables, never values. Both documents carry
  `"v": 1`: add fields, do not rename them. Docs: `docs/command-reference/scripts-and-agents.md`
- `azu verify`'s `contracts` step and `azu contracts:accept` are `contracts/contracts.cr`: a script in the project
  writes azu/contract's `Lock.entries` (azu 1.11.0+, `Contracts::MODULE`) to the file named by `AZU_CONTRACTS_OUTPUT`,
  compared by SHA-256 with `azu.contracts.lock` (`Contracts.document` writes the same bytes as azu's `Lock.to_json`).
  A change is `spec_mutation`; accepting it is a person's step, which the AGENTS.md template says
- `azu new` and `azu agents:init` write `AGENTS.md` from `templates/agents/AGENTS.md.ecr` (`AgentFiles`) and a
  `CLAUDE.md` that imports it. Every `azu` command and option that template names must be registered
  (`spec/azu_cli/agent_files_spec.cr`); when a generated convention changes, change the template too

## Development commands (`dev`, `routes`, `console`, `doctor`)

- A command answers with `Result#exit_code` (`usage_error` is 2); `machine_output?` keeps the CLI's own log lines off stdout
  (`routes`, `doctor`), and a command writes its data to `stdout` (a property, so specs capture it)
- `routes` compiles and runs a script that requires `./src/<project>.cr` and prints `Azu::CONFIG.router.route_info` plus the
  `Azu::Endpoint(Request, Response)` type arguments gathered by a macro (`route_listing/`); `console` runs `crystal i` and exits 2
  when the compiler has no interpreter (the official Docker images have none); `doctor` is a list of side-effect-free checks
  behind a `Diagnostics::System` seam (`diagnostics/`)
- `dev` = `dev_server/` (`Classifier`/`Batcher`/`Watcher` are pure and unit tested, `Builder`/`Child` run processes). Templates
  never rebuild; a failed build keeps the running app. `scripts/e2e_generated_app.sh` drives it; `E2E_SKIP_DEV=1` skips it
- Generated authentication throttles through its own `AuthThrottle` (`templates/auth/src/services`), not `Azu::Handler::Throttle`
  (that one keys by address only, on every path)

## Terminal UI (`src/azu_cli/ui`, design in `design/terminal-ui.md`)

- Standard library only (plus one `ioctl` binding). `UI::Terminal` detects color depth (`NO_COLOR` wins, `FORCE_COLOR`,
  `COLORTERM`/`TERM`), UTF-8 (ASCII glyphs otherwise, and in CJK locales), size; `Terminal.fake` for specs
- Screens are `UI::Screen`s: `update(event) -> Action` and `view(frame)`, no I/O, so specs drive them with keys and
  messages and compare `frame.to_text` (see `spec/azu_cli/ui`, `spec/azu_cli/dev_server/hud_spec.cr`). Never put a
  two-column glyph (emoji, CJK) in a frame: `Frame#text` replaces it with `?`
- `UI::Program` reads keys from `/dev/tty` in raw mode (no `\n` → CR: the inline renderer writes `\r\n`); inline frames
  leave the last column free. Anything printed to stdout while an inline frame is live shifts it: the CLI's log backend
  is synchronous for that reason
- Every command has `ui` (Base: `--ui`, then `AZU_UI`) and `rich?`; a command draws a card only when `rich?` and keeps its
  plain output otherwise (specs get plain, since their stdout is an `IO::Memory`). `Logger` styles its lines with
  `UI::Lines` and prints them above a live card (`UI::Rich.live`); `Database#run_crystal_script` is the card for a
  migration or seed script (`ScriptOutput` sorts its output)
- Commands report through `UI::Reporter` (`rich` card, `plain` lines, `json` NDJSON), chosen by `--ui`/`AZU_UI`, else
  rich only on a terminal with color, not in CI. Pipes and `--yes` must keep working without a terminal
- The process has one signal handler: anything that must happen on SIGINT/SIGTERM/SIGHUP (stop a child, restore the
  terminal, delete a file) is registered with `Termination.with`/`enter`, never `Process.on_terminate`, which
  would replace the handler. The exceptions are `jobs:worker` and `jobs:ui`, which wait for the program to drain instead
  of exiting, and the self-update, which has nothing else open.
  A `crystal run` a command waits for goes through `ScratchFile.run`, so it stops with the command
- `azu dev`'s Commands panel is `dev_server/control.cr`: a catalog of commands with triggers, `Control.outcome` parsing
  each one's plain output, and a `Runner` fiber that runs them one at a time as subprocesses (`AZU_UI=plain`,
  `AZU_CONTROL=1`), paused while the app builds. Never block the dashboard's fiber: `Runner#enqueue` wakes the runner
  with a non-blocking `select` send (`Channel#empty?` blocked it for good).
  The catalog lists every registered command but `Control::LEFT_OUT` (a spec checks it: a new command goes in one or the
  other); a command that prompts runs with `--force` behind the panel's `y` (`confirm`), `check` ones only read (`a`).
  Scrollable cards go through `Hud.window` (rows, height, offset, tail) and show its `21-40 of 80` badge
- `azu dev`'s Console panel: `dev_server/console.cr` (`Console.script` wraps a snippet after the declarations and
  kept assignments, `Console.outcome` reads `=> value`/crash/compile error, `Evaluator` runs `crystal run
  .azu_console.cr`: keep that one file name, the compiler's object cache is keyed on it) and `UI::Editor` (the
  multi-line input, `Editor.complete?` decides Enter). Ctrl-O is `Action::Handoff`: `Program` closes its key reader
  (a dup of the terminal), restores the terminal, runs `crystal i`, and takes the terminal back
- `azu dev`'s dashboard (`dev_server/hud.cr`) gets build/app/log events from `Commands::Dev` and telemetry from the app
  over `AZU_TELEMETRY_SOCKET` (azu's `Dev::Telemetry`, JSON lines, `"v": 1`; unknown fields ignored). The Mailers and Features views (`MailersTab`, `FeaturesTab` in `dev_server/diagnostic_tabs.cr`) read the snapshot's `dashboard.mailers` and `dashboard.flags`, the Storage view (`StorageTab`) `dashboard.storage`, the Mailbox view (`MailboxTab`) `dashboard.mailbox`, and the Pipeline view (`PipelineTab`, `dev_server/pipeline_tab.cr`, a flowchart of the handler chain drawn by `MissionControl#draw_pipeline`) reads `dashboard.pipeline`; the Deployments view (`DeploymentsTab`) has a stream of its own, `"stream": "deploy"`, from Flint's `flint/dev`, and is in the sidebar once that arrived; a new view goes in `MissionControl::Tab`, `NAVIGATION` and `SHORTCUTS`
- `azu generate` on a terminal (or with `--dry-run`/`--check`) runs itself in a shadow copy (`GeneratePlan`,
  `AZU_GENERATE_SHADOW=1` marks the inner run) and writes exactly what the preview showed; `azu undo` uses the records in
  `$XDG_STATE_HOME/azu`

## Looking at production (`azu connect`, `azu approve`)

- `remote/documents.cr` writes the texts azu's `src/azu/dev/remote/signed_approvals.cr` reads, and azu refuses a field it does not know:
  change both. Everything in them is checked before it is shown or signed
- `ssh_signer.cr` signs through `ssh-keygen -Y sign` (no private key is ever read), `session_key.cr` is the key of one session in memory,
  `deployment.cr` talks to the listener with a proof per request, `relay.cr` shows it to one browser on `127.0.0.1`, as a random name below `localhost` (a list of paths, a link that
  works once, `Host`/`Origin`/`Sec-Fetch-Site` checks), `tunnel.cr` is the ssh of its own (the snapshot HUD's `Target` stays as it is)
- `commands/dashboard_person.cr` is what both ask and remember; `memory.cr` (state directory, 0600, no secret in it), `desktop.cr` (clipboard, browser: the
  link goes through a private file, never through arguments) and `terminal`/`input` are seams: a spec never touches the real ones
- `Paste.read` throws away what was typed or pasted after the text, so that a line in somebody's message cannot answer the approver's question;
  the end-to-end check pastes such a `y`
- `azu approve` is a person's decision: no `--yes`, no `--json`, a terminal only. Neither command reads the project or its `.env`
- Edit mode (`azu connect --edit`): `relay.cr` takes one `POST` (`/changes`) and hands it to `questions.cr`, which has the app write the document
  and checks that it is for this person, session and deployment; `commands/connect/edit.cr` shows it (`change_text.cr`: what would not be seen is
  written out) and signs those bytes. The page never gets the document or the signature. `answers.cr` drops what was typed before the question
- `python3 scripts/check_remote_dashboard.py ./bin/azu ../azu` drives it all: an app in production mode, a private sshd, both commands on a
  terminal, a browser. Run it after a change here or in azu's listener (not in CI until azu's release has `azu/dev/remote`)

## Environment files (`.env`)

- The generated app file starts with `require "azu/env"; Azu::Env.load_all` BEFORE `require "azu"` (Azu::CONFIG reads
  PORT/HOST/CRYSTAL_ENV when azu is required). Precedence: process env > `.env.local` > `.env.<CRYSTAL_ENV>` > `.env`;
  a file never overrides a variable the process already has
- `AzuCLI.run` calls `load_project_env` (`AzuCLI::DotEnv`, `src/azu_cli/dot_env.cr`) before `Config.load!`, for every
  command except `new`, `init`, `help`, `version`, `completion`. The CLI does not depend on azu, so `DotEnv` is a copy of
  the parser in azu's `src/azu/env.cr`: change both, and keep `spec/azu_cli/dot_env_spec.cr` in step with `spec/azu/env_spec.cr`
- Trust model (best effort, not a sandbox): the CLI loads the `.env*` of whatever project it runs in and then spawns
  tools. `DotEnv` always skips the `UNSAFE_NAME` denylist (`LD_*`, `PATH`, `HOME`, `CC`/`CXX`/`*FLAGS`, `SHARDS_*`, `GIT_*`,
  `CRYSTAL_*` except `CRYSTAL_ENV`/`CRYSTAL_LOG_*`, `DOCKER_*`, `COMPOSE_*`, `SSH_*`, proxies, certs, interpreter and editor
  variables, ...), and applies any other name only if it matches `APP_NAME` (DATABASE_URL, PORT, `*_SECRET`, `*_URL`, ...)
  or is listed in the project's `.env.example` (so every name the generated `.env` holds must be in the generated
  `.env.example`: a spec checks it). The CLI still compiles and runs the project's own code, so it is NOT safe in an
  untrusted checkout. `load_project_env` honours the command's `--env` (a value starting with `-` and anything after `--`
  are ignored; `test` = `test`) before loading, and `azu test` warns when a shell `DATABASE_URL` will win.
  `spec/fixtures/dotenv_corpus.json` must stay identical to azu's (both specs pin its SHA256)
- Generated files: `.env` (git-ignored, chmod 0600, random secrets), `.env.development` / `.env.test` (committed, no secrets: `DATABASE_URL`, and `PERFORMANCE_MONITORING` in development),
  `.env.example` (committed, secrets blank), `.env.local` is git-ignored. Do not put empty values in `.env`: once it
  is loaded an empty `SSL_MODE=` replaces a default
- `scripts/e2e_generated_app.sh` unsets the secrets and asserts the app boots from `.env` alone, keeps its CSRF key
  across a restart, and refuses to boot in production without `CSRF_SECRET`

## Delivery files of generated projects

- `azu new --frontend` (`Generate::Frontend`, `generators/frontend.cr`; `tailwind` is the default and changes nothing): `vite` and `inertia-react|vue|svelte` write the node side (package.json, vite.config.js, entry, Inertia pages, `public/templates/app.jinja`) from that class, and the project templates branch on `vite?` / `inertia?` (app requires, `Azu::Inertia::Handler`, layout `vite_tags`, `INERTIA_SECRET`, Dockerfile node stage, CI asset build). `Project#rendered_file_entries` drops what the frontend replaces. They need `azu/vite` and `azu/inertia`, which `Project::AZU_VERSION` covers (until 0.1.64 only these projects asked for `~> 1.6`, through a `VITE_AZU_VERSION`); Inertia is version 3 (page in a JSON script element; CSRF header set in `router.on("before")` because the cookie is HttpOnly). `azu dev` starts `node_modules/.bin/vite` (`Commands::Dev#attach_vite`). The package versions are pinned in `Frontend`: check them with a real `npm install && npm run build` and a browser when they move
- Native desktop projects (`azu generate native`, `azu new --native`; `Generate::Native`, a `TemplateFiles`, templates in `templates/native/`): azu's `azu/native` in a Tauri window, macOS and Linux, no network port once installed. `Native::AZU_VERSION` (`>= 1.27.0, < 2.0`) is only for these projects; the window's crate is used by path from `lib/azu/native/shell`, and `NativeApp.lock_dependencies` starts from that crate's `Cargo.lock`. `azu dev --native` runs the window (debug crate, identifier + `.dev`) as the child in place of the server; `azu native:build` (`NativeBuild`) links the server statically but for the system's own libraries and refuses anything else (`NativeBuild` holds the allowed list), then runs the bundler. Migrations are compiled in (`src/db/native_migrations.cr`) and run on start, after a copy of the database. `scripts/e2e_native_app.sh` drives it (CI's `native-app` job, Linux and macOS): the `.deb` in a clean Ubuntu through the real window (`scripts/native_window.py`)
- The generated `vite.config.js` does not watch `lib`, `bin` and `src-tauri`: the shards link back to `lib`, and following that took many seconds at every start
- `azu generate scaffold --inertia` (`Generate::InertiaScaffold`, `generators/inertia_scaffold.cr`, a plain class): the web scaffold's model, services, requests and write endpoints, plus Inertia read endpoints, `<Ns>::{Record,Index,Show,New,Edit}Props` and page components per framework (`InertiaScaffold.framework` reads the adapter from package.json). The pages are drawn from `frontend/pages/<Ns>/fields.js`; props are always named `records`/`record` (a resource name can be a JavaScript reserved word). A delete sends `{id}` in its JSON body: with a JSON body the request contract does not read the path's id. Check a change with the browser (all three frameworks) and `scripts/e2e_frontend_app.sh`, which drives the scaffold's CRUD
- `azu new --docker` writes a multi-stage `Dockerfile` and `.dockerignore`; `--ci` (default `GitHub Actions`) writes
  `.github/workflows/ci.yml`. Both use `Generate::Project::CRYSTAL_VERSION` (also `.tool-versions`) and the package
  lists in `Generate::Project#build_packages` / `#runtime_packages`; change a Crystal version in one place. Both link
  with lld (`lld` in `build_packages`, `CC` = `Project::LINKER_CC`): the image's binutils 2.46 `ld` overflows the symbol
  version index past 32767 exported Crystal symbols and the binary dies at start (`undefined symbol: environ`). The
  CI jobs that build a generated project set the same `CC`; the CLI itself has ~25 version definitions and needs none
- Web and api apps `require "azu/dev"` (DevDashboard and PerformanceMonitor moved there; the generated shard.yml requires `Project::AZU_VERSION`, `>= 1.39.1, < 2.0`, for every project type: one constant in `generators/project.cr`. Pin history: `~> 0.5.118`, then `~> 1.0.4`, which resolved to azu 1.0.7 and left `azu generate mailer` and `azu generate feature` refusing in a new project (azu 1.6.0 is the first release with `azu/mail` and `azu/features`), then `~> 1.6`, then `>= 1.6.1, < 2.0` (1.6.1 renders a Spark state assigned records that equal the old ones by key, which the Spark scaffold relies on). Raise it when a generator starts to need a newer azu, and run the e2e gates on it. azu v0.5.111 is the first with the loopback default in development and `Azu::App#start`, v0.5.112 adds start-once and the container warning, v0.5.116 adds `Static`'s `except:`, v0.5.117 makes Static refuse unknown file types instead of raising a 500, v0.5.118 decides the types from its own table, not the host mime database (`azu/dev` is there since 0.5.69, `Azu::Env` since 0.5.99, the SQLite pragmas since 0.5.93); `E2E_AZU_BRANCH=<ref>` pins the generated project's azu to a branch in the e2e scripts, opt-in)
- Development handlers (DevDashboard, PerformanceMonitor) are mounted by `def self.dev_handlers` in the generated app
  file, guarded by `Azu::CONFIG.env.development?` at runtime, never by the environment at generation time. The monitor
  mounted is `Azu::CONFIG.performance_monitor` (non-nil with `PERFORMANCE_MONITORING=true`, which `.env.development`
  sets and `.env.example` lists), never a `PerformanceMonitor.new`: the dashboard reads that one, so a monitor of its
  own records requests the dashboard never shows. The e2e checks `/dev-dashboard` lists requests
- The generated app's `handlers` is `Array(HTTP::Handler)` (literal `of HTTP::Handler`): an array of a union of handler classes passed as `Array(HTTP::Handler)` is corrupted in optimized builds (IndexError / SIGSEGV at boot). `scripts/e2e_generated_app.sh` builds unoptimized, so only `scripts/e2e_docker.sh` (a `--release` build, CI's `docker-app` job) catches this class of bug
- Generated web apps mount `Azu::Handler::SecurityHeaders` (HSTS only with `Azu::CONFIG.tls?`) and, last, `Azu::Handler::Static.new(except: ["/templates"])` (web only) so `public/templates/*.jinja` is never served (whole-segment, case-insensitive, decoded and dot-segment-resolved match; a refused path falls through to the router's negotiated 404; the `except:` entries are validated by azu and raise `ArgumentError` when degenerate). Routes of your own under `/templates` still work (only the static file is hidden; the old DenyTemplates blocked every method; generated resource names avoid `Templates` through `Resource::RESERVED_NAMES`). Projects generated before this have their own `src/middleware/deny_templates.cr`: delete it and use `except:`. The e2e probes the spellings
- The app requires `./db/schema` only: `src/db/seed.cr` would run on every boot (`azu db:migrate` requires the migrations itself)
- The `Dockerfile` template starts with `FROM`, without a `# syntax=` line: that line makes BuildKit pull its frontend from the network

## Social sign-in (`azu generate auth --social`)

- `Generate::SocialAuth` (`generators/social_auth.cr`, a plain class): `src/services/social_auth.cr` (identity -> user, the sign-in, and `Authly.configure` at the end of the file), two endpoints that hand the request to `Authly::SocialAuthHandler`, an `Identity` model, the `authly` dependency (`AUTHLY_VERSION`), `.env.example`/`.env` and the sign-in page's buttons. With authentication already generated it adds only this
- Authly is configured in the service file, not an initializer: `azu db:migrate` loads `src/initializers/**` without the models the resolver names
- The callback answers a page with a meta refresh, not a redirect: the provider's redirect is cross-site, and a `SameSite=Strict` session cookie set there is not sent along a redirect
- An identity is never joined to an existing user by email; Apple is not offered (cross-site `POST` callback). Each provider's variables are listed in `.env.example` uncommented, so the CLI's `DotEnv` applies them

## Quality rules (from the PR reviews)

- A generator checks its input before it writes: `Commands::Generate#input_error` (names, `--record`, mailer methods,
  field types) and the generator's own `problem` (`Generate::Middleware.problem`, `Generate::Migration.problem`). A
  refusal is `usage_error` (exit code 2), also when it happens inside the preview (`GeneratePlan.refusal_code`)
- Generated security code fails closed and compiles as generated: the middleware types (`templates/middleware/types/`,
  one ECR file each) deny until configured, read secrets with `Azu::Env.secret`, and never allow `*`. Every type is
  compiled, mounted and driven by `scripts/check_generators.sh`: a new type or generator goes into that script
- A generator that needs a shard adds it with `ShardFile.add_dependency` and says to run `shards install`. A JoobQ queue
  runs one job class

- Validate every name a generator turns into code (identifiers, paths); never interpolate raw input into generated Crystal
- No hard-coded secrets in generated code: read them with `Azu::Env.secret("NAME")` (the environment value, a random
  one outside production, an error in production; never a per-file copy of that guard) and list a random value in
  the git-ignored `.env`. Azu reads `CRYSTAL_ENV` only
- Escape template output (`| e` on user values; azu autoescapes `.jinja` files since azu#221, so HTML you build yourself, such as `csrf_tag` or `csrf_metatag`, is printed with `| safe`); redirects after writes are 303
- Check what a generator would overwrite and refuse (`Auth.conflict`, duplicate migration class names)
- Specs must be able to fail: write the failing assertion first; do not claim a review that did not happen
- Do not document commands or flags that are not registered; `azu help` and `CLI_REFERENCE.md` list what exists.
  The block between the markers of `CLI_REFERENCE.md` and `docs/man/azu.1` are generated (`Commands::Reference`,
  `azu commands --format markdown|man`): after changing a command's options, description or examples run
  `make reference`, or `spec/azu_cli/commands/reference_spec.cr` fails. They hold no version and no date

## End-to-end gates

`scripts/e2e_frontend_app.sh [vite|inertia-react|inertia-vue|inertia-svelte]` generates a `--frontend` project, builds its assets with the real Vite, boots it and asks for the welcome page as a browser and as the Inertia client do (needs node 22+); an Inertia project also gets `generate scaffold --inertia` and its CRUD is driven with curl. CI runs it per frontend in the `frontend-app` job, on the azu release the generated shard.yml requires.

`scripts/e2e_generated_app.sh [web|api]` generates a project with the built `azu` binary, installs its shards,
compiles it, boots it and drives it with curl (scaffold CRUD, a Chat channel with two WebSocket clients, session
authentication, CSRF and cookie checks). `E2E_DB=postgresql` only boots (no database server). CI runs it in a
`crystallang/crystal` container (see `.github/workflows/crystal.yaml`).

`scripts/e2e_docker.sh [web|api]` builds the generated `Dockerfile` with the host docker, runs the container, checks
`/health` and `/`, the production guards (no `CSRF_SECRET` / `SESSION_SECRET` means exit with an error), the non-root
user, the HEALTHCHECK and the `/data` volume. It needs a docker daemon: CI runs it as the `docker-app` job (web and
api), on the runner itself with a CLI built there, and it is among the release's `needs`.

`scripts/e2e_browser_app.sh` drives a generated web app in real Chromium (scaffold CRUD, authentication, CSRF, a
channel with two clients, a 390px viewport, no JavaScript, migrations, a restart). It needs Node, Redis and Python
Playwright (`CHROMIUM_PATH` names a Chromium of your own). CI runs it as the `browser-app` job, which is among
the release's `needs`.

`scripts/e2e_update.sh OLD_AZU ARCHIVE NEW_VERSION` updates a real binary with a real release archive through a fake `curl`
on `PATH` (`--check`, a tampered archive, the swap, a second run). CI runs it as the `update` job.

Self-update: `azu update` (`commands/update.cr`, `self_update/`) installs the release's `azu-<os>-<cpu>.tar.gz` (static on
Linux, built by `scripts/build_release_binary.sh`, which fails on a library the system lacks: add no shard that links one,
GNU Readline was removed for that and its licence). `SelfUpdate::System` is the seam specs replace
(`spec/support/fake_update_system.cr`). Only a missing or unusable binary leads to a source build; a checksum mismatch never
does. `SelfUpdate::Notice` prints the daily notice from `$XDG_STATE_HOME/azu/latest-release` and never makes a command wait.
In CI the `release` job tags, `binaries` builds from that tag (the version is compiled in), `publish` creates the GitHub
release with the binaries and `SHA256SUMS`; a platform that failed is added by re-running its job. The archive names are in
the workflow matrix, the script and `Release::PLATFORM_ASSET`: change them together, and old CLIs stop finding them.
A manual run with `release_binaries` builds all four and publishes nothing.

Releases: every green push to master is released by `.github/scripts/release.py` (tested by `test_release.py`, which
the `release` job runs first). A docs-only push releases nothing, unless code merged since the latest release is still unreleased
(a release that found master moved is left to the next push): then it counts as code (the `changes` job). Its one bump commit changes `shard.yml` and stamps `CHANGELOG.md`: every
`## Unreleased` section with entries becomes `## v<version>` (a ` - topic` suffix is kept) under a fresh empty
`## Unreleased`. Write changelog entries under `## Unreleased`; never bump `shard.yml` or write a version heading by hand.

Running them locally with Docker (no Crystal on the host):

```bash
docker run --rm -v "$PWD":/work -w /work -e CC="cc -fuse-ld=lld" crystallang/crystal:1.22.1 \
  sh -c 'apt-get update && apt-get install -y libevent-dev libssl-dev libxml2-dev libyaml-dev libgmp-dev lld libsqlite3-dev sqlite3 curl \
         && shards install && shards build && scripts/e2e_generated_app.sh web'
scripts/e2e_docker.sh web      # on the host
```

## Reviews go through Vintage

Changes to this repository are reviewed and landed in Vintage (https://vintage-90pk.onrender.com/azutoolkit).

- Push the branch, then open the review with the Vintage MCP tool `vintage_submit_changeset` (repository, head,
  title, intent, why, claims). For a new commit on an open review, push and call it again with `review`.
- Do not open a pull request with `gh` or the GitHub API unless the user asks for one. Vintage adopts a
  hand-opened pull request with the owner of the GitHub account as the review's author, and the author of a review
  cannot approve it: with one maintainer, nobody can. A review opened by the agent is approved by its supervisor.
- Follow the review with `vintage_wait_for_work`, and ask to land with `vintage_request_land` once its policy is met.
- A session without the Vintage tools pushes the branch and says so.
