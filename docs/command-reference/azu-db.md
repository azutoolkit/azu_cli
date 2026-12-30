---
description: Create, migrate, roll back, reset, seed and inspect the database of a CQL project with the db:* commands.
---

# Database commands

The `db:*` commands manage the database of a CQL project: create it, run and roll back migrations, reset it, seed it and show migration status. They take the connection from `DATABASE_URL` or the `AZU_DB_*` variables, and the environment from `AZU_ENV` or `CRYSTAL_ENV`.

## Overview & visual demo

Create, migrate, inspect, and maintain the application database through CQL. Review migration changes before applying them, and use the command-specific options below for the intended environment.

<figure><img src="../assets/terminal-ui/17-db-migrate.png" alt="azu db:migrate card: validating migrations, then applied CreatePosts in 23.4s, with a warning about JoobQ configuration"><figcaption><p><code>azu db:migrate</code> on a color terminal: the card names the database, the migration it applied and the time. A warning from the app prints below the card.</p></figcaption></figure>

```mermaid
flowchart LR
  A["azu db:setup"] --> B{"database exists?"}
  B -->|no| C["db:create"]
  B -->|yes| D["db:migrate"]
  C --> D
  D --> E{"--seed and any seed file?"}
  E -->|yes| F["db:seed"]
  E -->|no| G["done"]
  F --> G
```

## Quickstart & command syntax

```bash
azu db:create
azu db:migrate
azu db:status
azu db:rollback --steps 2
azu db:reset --force --seed
azu db:seed
```

### Connection settings

The first of these that is set wins:

| Source                                                       | Used for                                            |
| ------------------------------------------------------------ | --------------------------------------------------- |
| `DATABASE_URL`                                               | The whole connection. Its path is the database name; its options (`?sslmode=...` on PostgreSQL, `?ssl-mode=...` on MySQL) apply to every `db:` command |
| `AZU_DATABASE_URL`                                           | The same, when `DATABASE_URL` is not set            |
| `AZU_DB_HOST`, `AZU_DB_PORT`, `AZU_DB_USER`, `AZU_DB_PASSWORD`, `AZU_DB_NAME` | The parts, when no URL is set. `DATABASE_NAME`, `DATABASE_USER` and `DATABASE_PASSWORD` are read as fallbacks |
| `AZU_DB_ADAPTER`                                             | The adapter. Without it, the driver in `shard.yml` decides (`pg`, then `sqlite3` or `mysql`) |
| `AZU_DB_POOL_SIZE`, `AZU_DB_POOL_TIMEOUT`, `AZU_DB_CHECKOUT_TIMEOUT` | Pool size (10) and timeouts in seconds (5)   |

Without a name, the database is `<project>_<environment>`: the name the project's CQL initializer falls back to, else the one in `shard.yml`, else the current directory. The environment is `AZU_ENV`, then `CRYSTAL_ENV`, then `development`. Before the command starts, the CLI loads the project's `.env` files for that environment. A variable already set in the shell wins over them. A command that destroys data (`db:drop`, `db:create --force`, `db:reset`, `db:rollback`, `db:schema:load --force`) refuses to run with exit `2` when that would turn `--env` around: `--env` was given, a `DATABASE_URL` is set in the shell, and the project's files name another database for that environment.

### azu db:create

```bash
azu db:create
azu db:create --database blog_test
azu db:create --force                 # drop an existing database first
```

| Option                  | Short | Meaning                                                  | Default   |
| ----------------------- | ----- | -------------------------------------------------------- | --------- |
| `--database NAME`       | `-d`  | Create this database instead of the configured one       | configured name |
| `--force`               | `-f`  | Drop the database first when it exists                   | off       |
| `--env ENV`             | `-e`  | Load `.env.ENV` and use that environment's name          | environment |

Without `--force`, an existing database is an error (exit `1`). On PostgreSQL and MySQL it compiles a short script in the project that calls CQL's `CQL::Database.create` (so the project's `shards install` must have run); the URL reaches the script through the environment, never its source. On SQLite it creates the file and its directory.

### azu db:drop

```bash
azu db:drop
azu db:drop --force
```

| Option            | Short | Meaning                                  | Default |
| ----------------- | ----- | ---------------------------------------- | ------- |
| `--database NAME` | `-d`  | Drop this database instead               | configured name |
| `--force`         | `-f`  | Do not ask first                         | off     |
| `--env ENV`       | `-e`  | As for `db:create`                       | environment |

It asks `Are you sure you want to drop database '<name>'? [y/N]:` unless `--force` is set. On PostgreSQL and MySQL it runs CQL's `CQL::Database.drop` in a script compiled in the project; on PostgreSQL with `force: true`, which ends the other connections first (`WITH (FORCE)`, PostgreSQL 13 or later). In the `production` environment it is refused, with every adapter, unless `CQL_ALLOW_DESTRUCTIVE=1` is set; the same applies to `db:reset`, `db:create --force` and `db:schema:load --force`. CQL also refuses in the other environments the project protects (`protected_environments`), on PostgreSQL and MySQL. On SQLite it deletes the file and its `-wal`, `-shm` and `-journal` files.

### azu db:migrate

```bash
azu db:migrate
azu db:migrate --steps 1
azu db:migrate --version 20261023111721
azu db:migrate --dry-run
```

| Option              | Short | Meaning                                                              | Default     |
| ------------------- | ----- | -------------------------------------------------------------------- | ----------- |
| `--steps N`         | `-s`  | Apply the next `N` pending migrations                                | all pending |
| `--version N`       | `-v`  | Migrate up to version `N` (CQL's `up_to`)                            | all pending |
| `--dry-run`         |       | List what would run. Writes nothing, creates no SQLite file          | off         |
| `--test-rollback`   |       | Prove that every migration reverses, instead of migrating                | off      |
| `--skip-validation` |       | Skip the migration checks that run first                             | off         |
| `--verbose`         |       | Show the database details                                            | off         |
| `--env ENV`         | `-e`  | As for `db:create`                                                   | environment |

Before it runs anything, it validates the migration files; an error stops the run unless `--skip-validation` is set. For SQLite, a missing file is created. For PostgreSQL or MySQL the database must exist. The migrations are the `.cr` files in `src/db/migrations/`. When `src/db/schema.cr` declares the schema with `Azu::CQL.schema`, CQL's migrator regenerates it from the database after migrating (and after `db:rollback`), under the same declaration: edit the database with a migration, not that file, since hand edits are replaced. A schema file written another way is left alone, and so is the file in a project whose cql is older than 1.2.1 (`shards update cql` after requiring `>= 1.2.8, < 2.0`). `db:migrations:verify` and `--test-rollback` never rewrite it.

`--test-rollback` applies every migration to a new, empty database, rolls them back one at a time and applies them again, then drops that database. Yours is not touched. On PostgreSQL and MySQL the user needs the right to create a database. `db:migrations:verify` does the same unless `--no-rollback` is given.

### azu db:rollback

```bash
azu db:rollback
azu db:rollback --steps 3
azu db:rollback --version 20261023111721
azu db:rollback --dry-run
```

| Option        | Short | Meaning                                                              | Default |
| ------------- | ----- | -------------------------------------------------------------------- | ------- |
| `--steps N`   | `-s`  | Roll back the last `N` applied migrations                            | `1`     |
| `--version N` | `-v`  | Roll back every applied migration after version `N`, which stays      | off     |
| `--dry-run`   |       | List what would be rolled back. Writes nothing                       | off     |
| `--force`     | `-f`  | Skip the warning and the question                                    | off     |
| `--verbose`   |       | Show the database details                                            | off     |
| `--env ENV`   | `-e`  | As for `db:create`                                                   | environment |

Without `--force` it lists the migrations, warns about data loss, and asks `Are you sure you want to continue? [y/N]:`.

### azu db:reset

```bash
azu db:reset
azu db:reset --force --seed
```

| Option      | Short | Meaning                                                            | Default |
| ----------- | ----- | ------------------------------------------------------------------ | ------- |
| `--force`   | `-f`  | Do not ask first                                                   | off     |
| `--seed`    |       | Seed after the migrations, when the project has a seed file        | on      |
| `--no-seed` |       | Do not seed                                                        | off     |
| `--env ENV` | `-e`  | As for `db:create`                                                 | environment |

It drops the database if it exists, creates it, runs every migration and then seeds it, unless `--no-seed` is given or the project has no seed file. A seed that fails makes the reset exit `1`.

### azu db:setup

```bash
azu db:setup
azu db:setup --seed
```

| Option      | Meaning                                                                  | Default |
| ----------- | ------------------------------------------------------------------------ | ------- |
| `--seed`    | Seed after the migrations                                                | off     |
| `--no-seed` | Do not seed                                                              | on      |
| `--env ENV` | As for `db:create`                                                       | environment |

It creates the database when it is missing, then migrates. With `--seed` it runs `db:seed`, when the project has a seed file. A seed that fails makes the setup exit `1`; the database stays created and migrated.

### azu db:seed

```bash
azu db:seed
azu db:seed --list
azu db:seed --status
azu db:seed --file src/db/seeds/development/001_users.cr
azu db:seed --only users,posts
```

| Option          | Short | Meaning                                                              | Default |
| --------------- | ----- | -------------------------------------------------------------------- | ------- |
| `--file PATH`   | `-f`  | Run one seed file, which must be inside the project                  | off     |
| `--only A,B`    |       | Run the named seeds from the seed directories                        | off     |
| `--list`        |       | List the seed files for the environment                              | off     |
| `--status`      |       | Show which seeds have run                                            | off     |
| `--force`       |       | Run seeds again that have run before                                 | off     |
| `--verbose`     |       | Show the database details                                            | off     |
| `--env ENV`     | `-e`  | As for `db:create`                                                   | environment |

Without options it runs `src/db/seed.cr` (when it holds code, not only comments), then `src/db/seeds/<environment>/*.cr`, then `src/db/seeds/shared/*.cr`, each in name order. Seeds are compiled inside the project, so they use its models and schema. Each seed is recorded in the `seed_versions` table when it runs, and a recorded seed is skipped the next time. `--list` prints `name<TAB>path` and `--status` prints `ran` or `pending`, a tab and the name, one line per seed.

### azu db:status

```bash
azu db:status
```

Lists every migration with its version, name and applied time, or `pending`. On a color terminal it draws a card with the database in the title. Elsewhere it prints a plain table with the same columns and a `Total:` line. It takes only `--env`.

<details>

<summary>Other db:* commands</summary>

| Command                    | Does                                                    | Options                                                                  |
| -------------------------- | ------------------------------------------------------- | ------------------------------------------------------------------------ |
| `azu db:schema:load`       | Load schema from file                                   | `--file PATH` (`-f`), `--force`, `--yes` (`-y`), `--env` (`-e`) |
| `azu db:data:migrate`      | Run pending data migrations                             | `--version N` (`-v`), `--steps N` (`-s`), `--verbose`, `--dry-run`, `--env` (`-e`) |
| `azu db:migrations:verify` | Verify all migrations can be applied and rolled back    | `--no-rollback`, `--verbose`, `--env` (`-e`)                             |
| `azu db:validate`          | Validate database configuration and connectivity        | `--no-connection`, `--no-permissions`, `--no-migrations`, `--env` (`-e`) |

`db:schema:load` reads `src/db/schema.cr`, or the file `--file` names. `--force` drops the schema's tables, with their rows, and creates them again; it asks first, unless `--yes` is given. A `.sql` file is run whole: on PostgreSQL and SQLite in one transaction, so a file with an error loads nothing. A PostgreSQL dump that holds rows as `COPY ... FROM stdin` needs `psql`; make it with `pg_dump --schema-only` or `--inserts` to load it here.

</details>

To write a migration, use [`azu generate migration`](../generators/migration.md).

## Realistic output

{% code title="terminal: azu db:drop (without --force)" %}
```text
Are you sure you want to drop database 'blog_development'? [y/N]: 
```
{% endcode %}

*The question waits on the same line. An answer that starts with `y` goes ahead; anything else cancels. The name is the one the command resolved.*

{% code title="terminal: azu db:rollback (without --force)" %}
```text
Are you sure you want to continue? [y/N]: 
```
{% endcode %}

*Printed after the list of migrations to be rolled back and a data-loss warning.*

{% code title="terminal: azu db:reset (without --force)" %}
```text
Are you sure you want to reset database 'blog_development'? All data will be lost. [y/N]: 
```
{% endcode %}

*The reset drops the database before it recreates it, so answer `N` if you are not sure which database this is.*

## Do's and don'ts

{% hint style="info" %}
**Pro tip:** `azu db:rollback --dry-run` lists the migrations it would roll back. Read the list before you confirm the real run.
{% endhint %}

{% hint style="success" %}
Run `azu db:status` after `azu db:migrate` in a deploy script. It shows which migrations applied and which are still pending.
{% endhint %}

{% hint style="warning" %}
On PostgreSQL and MySQL, `db:migrate` does not create the database. Run `azu db:create` first, or use `azu db:setup`. SQLite creates its file on first use.
{% endhint %}

{% hint style="warning" %}
`--env test` loads `.env.test`, but it does not replace a `DATABASE_URL` that is already set in your shell. Unset the variable or use `--env` on a clean shell.
{% endhint %}

{% hint style="warning" %}
`--database` exists only on `db:create` and `db:drop`. The other commands use `DATABASE_URL`, the `AZU_DB_*` variables, or the inferred name.
{% endhint %}

{% hint style="danger" %}
Don't run `azu db:reset --force` against a database with data you need. It drops the database, and `--force` skips the question that would have stopped you.
{% endhint %}
