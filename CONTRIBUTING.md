---
description: How to set up, build, test and change Azu CLI, with the quality rules and the end-to-end gates CI runs.
---

# Contributing to Azu CLI

## Overview & visual demo

Azu CLI is a Crystal program. Commands live in `src/azu_cli/commands/`, generators in `src/azu_cli/generators/` with their templates beside them, and specs in `spec/`. A change is ready when `crystal spec`, the format check and the generated-app gate pass, and the docs describe what the command really prints.

<figure><img src="docs/assets/terminal-ui/11-generate-preview.png" alt="azu generate preview: the file list and a diff"><figcaption><p>Check a generator change here first. The preview lists every file the generator would write, with a diff for each edit.</p></figcaption></figure>

```mermaid
flowchart LR
  A["Fork and clone"] --> B["shards install, make build"]
  B --> C["Write a failing spec"]
  C --> D["Change src/azu_cli"]
  D --> E["crystal spec, format check, e2e gate"]
  E --> F["Update the docs"]
  F --> G["Open a pull request"]
```

## Quickstart & command syntax

### Set up and build

Fork the repository on GitHub, then clone your fork. Crystal 1.22.3 is the version the repository is pinned to (`.tool-versions`). CI also builds with the latest Crystal release.

```bash
git clone https://github.com/<your-user>/azu_cli
cd azu_cli
shards install
make build          # builds bin/azu, which the integration specs run
crystal spec
```

| Task                    | Command                                                                       |
| ----------------------- | ----------------------------------------------------------------------------- |
| Install shards          | `shards install`                                                              |
| Build `bin/azu`         | `make build`, or `crystal build -o bin/azu src/azu_cli.cr -p --no-debug`      |
| Install on your `PATH`  | `make install` (copies to `/usr/local/bin/azu`, may need sudo)                |
| Run from source         | `crystal run src/azu_cli.cr -- doctor`                                        |
| All specs               | `crystal spec`                                                                |
| One spec file           | `crystal spec spec/azu_cli/integration/joobq_generator_spec.cr`               |
| Format and docs check   | `make lint` (`crystal tool format --check ./src ./spec`, ameba on `./src`, `scripts/check_docs.py`) |
| What CI checks          | `make lint`, `make spec`, `make e2e`                                          |

### End-to-end gates

The gates generate a real project with the built `bin/azu`, install its shards, compile it, boot it and drive it with `curl`: scaffold CRUD, a chat channel, session authentication, CSRF and cookies. Run them after `make build`.

```bash
scripts/e2e_generated_app.sh web      # or: api
E2E_DB=postgresql scripts/e2e_generated_app.sh web   # boots only, no database server
scripts/e2e_docker.sh web             # needs a docker daemon; CI runs it as the docker-app job
```

| Variable          | Effect                                                                                  |
| ----------------- | --------------------------------------------------------------------------------------- |
| `E2E_DB`          | Database for `azu new`. Unset means SQLite. `postgresql` only boots the app             |
| `E2E_SKIP_DEV`    | `1` skips the `azu dev` check, which adds two compiles                                   |
| `E2E_REDIS_URL`   | A Redis to run a generated JoobQ job through. Unset skips that check                    |
| `E2E_AZU_BRANCH`  | Pins the generated project's azu dependency to a branch, for example `master`           |
| `AZU_BIN`         | The azu binary to test. Defaults to `bin/azu` in the repository                         |
| `KEEP_TMP`        | `1` keeps the temporary project for debugging                                           |

Without Crystal on the host, run the web gate in the official image. This is the command from the project's `CLAUDE.md`:

```bash
docker run --rm -v "$PWD":/work -w /work -e CC="cc -fuse-ld=lld" crystallang/crystal:1.22.1 \
  sh -c 'apt-get update && apt-get install -y libreadline-dev libevent-dev libssl-dev libxml2-dev libyaml-dev libgmp-dev lld libsqlite3-dev sqlite3 curl \
         && shards install && shards build && scripts/e2e_generated_app.sh web'
```

### Adding a command

1. Create the file in `src/azu_cli/commands/`. A subdirectory such as `commands/jobs/` is fine. `azu_cli.cr` loads `commands/**` with a glob, so no `require` is needed.

   ```crystal
   module AzuCLI
     module Commands
       class Hello < Base
         @loud = false

         def initialize
           super("hello", "Say hello from the project")
         end

         def execute : Result
           stdout.puts(@loud ? "HELLO" : "hello")
           success("hello printed")
         end

         # Options are declared once; --help, --json and --ui come from the base class.
         protected def options(parser : OptionParser) : Nil
           parser.on("--loud", "Say it in capitals") { @loud = true }
         end

         def examples : Array(String)
           ["azu hello", "azu hello --loud"]
         end
       end
     end
   end
   ```

2. Register it in `CLI#setup_commands` in `src/azu_cli/cli.cr`: `register_command("hello", Commands::Hello)`. Add aliases the same way.
3. `azu hello --help` is generated from `options`, `usage_arguments`, `help_notes` and `examples`. An option the command does not declare is exit code 2; `spec/azu_cli/commands/contract_spec.cr` checks both on every registered command.
4. If the command writes data to stdout, as `azu doctor` does, override `machine_output?` so the CLI adds no log lines to it. Write to `stdout`, not `STDOUT`, so specs can capture it.
5. Add a spec in `spec/azu_cli/commands/`. `version_spec.cr` and `doctor_spec.cr` are short examples.
6. Document it: a page under `docs/commands/`, listed in `docs/SUMMARY.md`.

### Adding a generator

1. Copy the closest generator. `src/azu_cli/generators/middleware.cr` is a small one. It is a `Teeplate::FileTree` whose `directory` points at its template folder, with an `OUTPUT_DIR` constant. Templates are ECR files that read instance variables such as `<%= @name %>`.

   ```crystal
   require "teeplate"

   module AzuCLI
     module Generate
       class Hello < Teeplate::FileTree
         directory "#{__DIR__}/../templates/hello"
         OUTPUT_DIR = "./src/hellos"

         property name : String

         def initialize(@name : String)
         end
       end
     end
   end
   ```

2. Validate the name before it reaches generated code. `Generate::Channel.name_error` and `Generate::Resource.name_error` return the message to show.
3. Describe it in `GeneratorCatalog::SPECS` (`src/azu_cli/commands/generator_catalog.cr`: the help, `azu commands` and completion read that list) and wire it into `src/azu_cli/commands/generate.cr`: a `when "hello"` branch in the `case @generator_type.downcase` of `execute`, and a `generate_hello` method that calls `render_generator(generator, Generate::Hello::OUTPUT_DIR)`. Refuse bad input in `input_error` (exit code 2) before anything is written, and add the generator to `scripts/check_generators.sh`, which compiles and runs what every generator writes.
4. Add an integration spec in `spec/azu_cli/integration/`. Use `with_temp_project` and `run_generator`: they run `bin/azu` in a temporary directory, so rebuild first.

### Pull requests

1. Create a branch: `git checkout -b my-new-feature`.
2. Commit and push: `git push origin my-new-feature`.
3. Open a pull request against `master`. CI runs on the pull request: the matrix (Crystal 1.22.1 and latest) and the generated-app gates must pass.

## Realistic output

`azu version` writes plain text when its output is not a terminal, such as a pipe. The text comes straight from the version command:

{% code title="terminal: azu version | cat" %}
```text
Azu CLI v0.1.62
Crystal 1.22.1
```
{% endcode %}

*The version comes from `shard.yml`, and the Crystal line is the compiler that built the binary.*

## Do's and don'ts

Quality rules from the PR reviews. Every change is held to them:

- Validate every name a generator turns into an identifier or a path. Never interpolate raw input into generated Crystal.
- No hard-coded secrets. Generated code reads them with `Azu::Env.secret("NAME")`, and a random value goes in the git-ignored `.env`.
- Escape template output with `| e` on user values. HTML you build yourself is printed with `| safe`.
- Redirects after a write answer `303`.
- Check what a generator would overwrite and refuse it, as `Generate::Auth.conflict` does. Migration class names must be unique.
- Document only commands and flags that are registered. `azu help` lists what exists.

{% hint style="success" %}
Write the failing assertion first. A spec that cannot fail proves nothing, so watch it fail before you write the fix.
{% endhint %}

{% hint style="info" %}
**Pro tip:** `azu generate <type> <name> --dry-run` shows the files a generator would write. Use it to check a template change without touching the project.
{% endhint %}

{% hint style="warning" %}
The integration specs run `bin/azu`, not the code in `src/`. After you change the CLI, run `make build` before `crystal spec`, or those specs test the old binary.
{% endhint %}

{% hint style="danger" %}
Don't write generated test projects into the repository. The integration helpers create them in the system temp directory. Don't commit `.env` or a secret value, even in a fixture.
{% endhint %}

For the documentation rules, see [Writing documentation](design/writing-docs.md), and run `python3 scripts/check_docs.py` before you push.

How the CLI works inside, for contributors, is in [`design/`](design): the [command lifecycle](design/cli-lifecycle.md), the [generator system](design/generator-system.md), the [template engine](design/template-engine.md) and the [terminal UI design](design/terminal-ui.md). These are not part of the published docs.
