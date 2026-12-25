---
description: Generate a CQL migration from its name, so create, add, remove, index and drop steps come out right, with the table registered in schema.cr.
---

# Migration

`azu g migration` writes one `CQL::Migration` class under `src/db/migrations/`. The name decides what the migration does: `create_comments` makes a table and registers it in `src/db/schema.cr`, `add_slug_to_posts` adds a column, and `remove_title_from_posts` drops one. Run the file with `azu db:migrate`.

## Overview & visual demo

Generate a schema migration for CQL. Review the forward and reverse changes, apply them with `azu db:migrate`, and verify the resulting application behavior.

<figure><img src="../assets/terminal-ui/17-db-migrate.png" alt="azu db:migrate applying the CreatePosts migration"><figcaption><p><code>azu db:migrate</code> runs every migration that is not applied yet. The generator only writes the file.</p></figcaption></figure>

```mermaid
flowchart LR
  A["azu g migration add_slug_to_posts slug:string"] --> B{"Name prefix"}
  B -->|create_| C["change: create_table"]
  B -->|"add_..._to_"| D["change: add_column"]
  B -->|"remove_..._from_"| E["change: remove_column"]
  B -->|"add_index_to_"| F["change: add_index"]
  C --> G["src/db/schema.cr gets the table"]
  D --> H["azu db:migrate"]
  E --> H
  F --> H
  G --> H
```

## Quickstart & command syntax

```bash
azu g migration create_comments body:text post_id:int64:ref:posts
azu g migration add_slug_to_posts slug:string
azu db:migrate
```

{% tabs %}
{% tab title="Create" %}
```bash
azu g migration create_comments body:text post_id:int64:ref:posts
```

A new table, with `id` and the timestamps added for you. `ref:posts` adds the foreign key.
{% endtab %}

{% tab title="Add or remove" %}
```bash
azu g migration add_slug_to_posts slug:string
azu g migration remove_title_from_posts title:string
```

The `name:type` arguments are the columns (`add_avatar_to_users avatar_url:string` adds `avatar_url`). Without arguments the name gives them, `_and_` between two (`add_avatar_url_and_bio_to_users` adds `avatar_url` and `bio`, both `String`).
{% endtab %}

{% tab title="Index" %}
```bash
azu g migration add_index_to_posts slug:string
```

One `add_index` per attribute, named `idx_<table>_<column>`.
{% endtab %}

{% tab title="Any other name" %}
```bash
azu g migration BackfillSlugs
```

A name that matches none of the prefixes gives a migration with an empty `up` and `down`, named after it (`BackfillSlugs` in `<version>_backfill_slugs.cr`). The generator does not guess a table from such a name, so `name:type` arguments with it are refused (exit code 2).
{% endtab %}

{% tab title="Roll back" %}
```bash
azu db:rollback --steps 1      # undo the newest migration
azu db:status                  # applied and pending migrations
```
{% endtab %}
{% endtabs %}

Every migration has one `change` method. `azu db:migrate` runs it forward; `azu db:rollback` undoes it, last step
first. A step that cannot be undone raises CQL's `IrreversibleMigration` on rollback, before anything runs.

| Name starts with | What `change` holds | Rolled back by |
| --- | --- | --- |
| `create_<table>` | `create_table`, also registered in `schema.cr` | dropping the table |
| `add_<cols>_to_<table>` | `add_column ..., null: true` | removing the columns |
| `remove_<cols>_from_<table>` | `remove_column` with the column's type | adding them back |
| `change_<cols>_in_<table>` | `change_column` | nothing until you add `from: OldType` (irreversible as written) |
| `add_index_to_<table>` | `add_index` per attribute, named `idx_<table>_<col>` | removing the indexes |
| `remove_index_from_<table>` | `remove_index` per attribute | adding them back |
| `delete_<table>`, `drop_<table>` | `drop_table` | nothing: give `drop_table` the table's block to make it reversible |
| anything else, such as `update_<table>` | an empty `change_table` block to fill in | what you write in it |

| Option | Meaning | Default |
| --- | --- | --- |
| `--force` | Overwrite the file if it exists | off |
| `--dry-run` | List the file, write nothing | off |
| `--yes` | Write without asking (a terminal still shows the preview) | off |

Attribute types and modifiers are the same as in the [scaffold](scaffold.md). A migration does not check them: an unknown type becomes a `String` column.

## Realistic output

{% code title="src/db/migrations/20261218032631_create_comments.cr" %}
```crystal
require "cql"

# Migration to create comments table
# Generated at 2026-12-18 03:26:31 UTC
class CreateComments < CQL::Migration(20261218032631_i64)
  # `change` runs forward on `azu db:migrate` and is undone, last step first, on `azu db:rollback`.
  def change
    create_table :comments do
      primary :id, Int64, auto_increment: true
      text :body, sql_type: :text
      column :post_id, Int64
      timestamps
      foreign_key [:post_id], references: :posts, references_columns: [:id]
    end
  end
end
```
{% endcode %}

*The table block is written in the migration and also appended to `src/db/schema.cr`, shown below, so the models compile before you migrate.*

{% code title="src/db/schema.cr (the block appended by create_comments)" %}
```crystal
  table :comments do
    primary :id, Int64, auto_increment: true
    text :body, sql_type: :text
    column :post_id, Int64
    timestamps
    foreign_key [:post_id], references: :posts, references_columns: [:id]
  end
```
{% endcode %}

*A create migration registers its table here, once. The models read their columns from this file. After `azu db:migrate` (and `azu db:rollback`) the whole file is regenerated from the database, so do not edit it by hand.*

{% code title="src/db/migrations/20261218032632_add_slug_to_posts.cr" %}
```crystal
require "cql"

# Migration to add columns to posts table
# Generated at 2026-12-18 03:26:31 UTC
class AddSlugToPosts < CQL::Migration(20261218032632_i64)
  # `change` runs forward on `azu db:migrate` and is undone, last step first, on `azu db:rollback`.
  def change
    add_column :posts, :slug, String, null: true
  end
end
```
{% endcode %}

*The file for `add_slug_to_posts slug:string`. Note there is no `index` here: see the warning below.*

## Do's and don'ts

{% hint style="success" %}
Name each migration for one change, and put indexes in their own `add_index_to_<table>` migration. A single purpose makes the rollback obvious.
{% endhint %}

{% hint style="info" %}
**Pro tip:** the generator refuses a second migration whose class exists already (`CreatePosts`, `AddSlugToPosts`): two classes of one name do not compile. Check the list before you generate.
{% endhint %}

{% hint style="warning" %}
`index` and `unique` on an `add_` migration are ignored. `slug:string:index` writes a plain `add_column :posts, :slug, String, null: true`. Add the index with `azu g migration add_index_to_posts slug:string`.
{% endhint %}

{% hint style="info" %}
A `text` field is written with `sql_type: :text`, because CQL's `String` is a `VARCHAR(255)` on MySQL. `text:index` leaves it out: MySQL cannot index a whole `TEXT`.
{% endhint %}

{% hint style="danger" %}
A `delete_` migration (`drop_table` without the table's block) and a `change_` migration (`change_column` without `from:`) cannot be undone as generated: `azu db:rollback` raises CQL's `IrreversibleMigration` and changes nothing. Give `drop_table` the table's block, or `change_column` its `from: OldType`, to make them reversible. A dropped table's data is gone either way.
{% endhint %}

<details>

<summary>Migration versions and file names</summary>

The version is a timestamp in UTC. If the newest migration is in the current second or later, the new one takes the second after it, so two generated in the same second never share a version.

The file name is `<version>_<stem>.cr`. For `create_` and table-changing names the stem is the table (`create_comments`). Other names keep their full text (`add_slug_to_posts`), so two changes to one table do not collide.

</details>

<details>

<summary>Running and rolling back</summary>

```bash
azu db:migrate                # run pending migrations
azu db:rollback --steps 2     # undo the newest two
azu db:status                 # what is applied
```

See [database commands](../command-reference/azu-db.md) for the rest.

</details>
