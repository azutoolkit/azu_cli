---
description: Generate a full CRUD resource in one command, with the model, migration, endpoints, requests, services, pages and templates.
---

# Scaffold

`azu g scaffold` writes a complete CRUD resource in the Azu contract style: a model and its migration, seven endpoints, request contracts, services, pages and Jinja templates. In an API project, or with `--api-only`, it writes JSON responses instead of pages and templates. [`azu g api_resource`](api-resource.md) is the same generator with the API layout forced on.

For live database CRUD with typed Spark events, paging and updates between open tabs, add `--spark`: `azu generate scaffold Product name:string price_cents:int32 active:bool --spark`. See [Spark components and live scaffolds](spark.md) for supported fields, deployment wiring and authorization boundaries.

In an Inertia project (`azu new --frontend inertia-react|inertia-vue|inertia-svelte`), add `--inertia` and the pages are components of that framework instead of Jinja templates: `azu generate scaffold Post title:string body:text --inertia`.

## Overview & visual demo

Generate a complete CRUD starting point with models, migrations, endpoints, and UI wiring. Add `--spark` for live CRUD; review the generated files before applying the migration.

<figure><img src="../assets/terminal-ui/11-generate-preview.png" alt="azu generate scaffold preview listing 28 new files and one changed schema file, with the schema diff"><figcaption><p><code>azu g scaffold comment</code> on a terminal: the file list, the <code>schema.cr</code> diff, and the count to write. Nothing is written until you press Enter.</p></figcaption></figure>

```mermaid
flowchart LR
  A["azu g scaffold post title:string"] --> B{"Project kind"}
  B -->|web| C["Model, migration, 7 endpoints, 4 pages, 5 templates"]
  B -->|"--api-only"| D["Model, migration, 5 endpoints, 2 responses"]
  C --> E["Requests and services"]
  D --> E
  E --> F["schema.cr declares the table"]
  F --> G["azu db:migrate, then azu serve"]
```

## Quickstart & command syntax

```bash
azu g scaffold post title:string body:text published:bool
azu db:migrate
azu serve
```

{% tabs %}
{% tab title="Web" %}
```bash
azu g scaffold post title:string body:text published:bool
```

Seven endpoints, four pages and five templates. `new` and `edit` exist because a web app has forms.
{% endtab %}

{% tab title="API" %}
```bash
azu g scaffold post title:string body:text --api-only
azu g api_resource post title:string body:text      # the same, as a named generator
```

Five endpoints (no `new` or `edit`) and JSON response classes. An API project gets this without the flag.
{% endtab %}

{% tab title="Inertia" %}
```bash
azu g scaffold post title:string body:text published:bool --inertia
npm run build        # or leave `azu dev` running: Vite picks the pages up
```

The model, services, request contracts and the three writing endpoints are the web scaffold's. The four reading endpoints answer `Azu::Inertia::Response(Posts::<Action>Props)`, typed props in `src/pages/posts/`, and the pages are `frontend/pages/Posts/{Index,Show,New,Edit,Form}` in the project's framework, drawn from the field list in `fields.js`. A write still answers `303`; a refused one comes back to its form with `errors`, and what was typed is kept.

It needs an Inertia project and every layer: `--skip`, `--spark` and `--api-only` are refused with it, and it never replaces a page that exists.
{% endtab %}

{% tab title="Preview" %}
```bash
azu g scaffold post title:string body:text --dry-run   # list the files, write nothing
```

On a terminal, `azu g` shows the same preview and waits for Enter; `--dry-run` only lists it.
{% endtab %}

{% tab title="Skip" %}
```bash
azu g scaffold post title:string --skip template,page   # no pages or templates
azu g scaffold post title:string --skip migration       # no migration
azu g scaffold post title:string --skip model           # migration only, no model
```

`--skip` takes a comma-separated list of `model`, `migration`, `endpoint`, `request`, `service`, `page`, `template` and `response`.
{% endtab %}
{% endtabs %}

| Option | Meaning | Default |
| --- | --- | --- |
| `--api-only` | JSON responses, no pages or templates, no `new` or `edit` | off (on in an API project) |
| `--web-only` | Pages and templates even in an API project | off |
| `--skip LIST` | Leave out the listed components | none |
| `--force` | Overwrite existing files | off |
| `--dry-run` | List the files and changes, write nothing | off |
| `--check` | Type-check the project with the new files before writing | off |
| `--yes` | Write without asking (a terminal still shows the preview) | off |
| `--ui MODE` | `rich` or `plain` | `rich` on a terminal |

The name is the resource. `Post`, `posts` and `post` all mean the same resource. A name is refused when it is not a Crystal identifier, when its singular and plural are the same, or when it would hide a constant the generated code uses (`Status`, `Request`, `Response` and so on).

Attributes are `name:type[:modifier]`. A trailing `?` on the type makes the column nullable.

| Type | Crystal type | Column and form |
| --- | --- | --- |
| `string`, `email`, `url` | `String` | `text` column, `<input type="text">` |
| `text` | `String` | `text` column, `<textarea>` |
| `int32`, `integer` | `Int32` | `column :n, Int32`, number input |
| `int64` | `Int64` | `column :n, Int64`, number input |
| `float32`, `float64`, `float` | `Float32`, `Float64` | number input |
| `bool`, `boolean` | `Bool` | `boolean ..., default: false`, checkbox |
| `time`, `datetime`, `date` | `Time` | `column`; `date :name` for `date` |
| `json` | `JSON::Any` | `column` |
| `uuid` | `UUID` | `text` column, read with `CQL::UUIDConverter` |
| `references`, `belongs_to` | `Int64` | foreign key, see below |
| `attachment`, `attachments` | one file, several files | no column: a file input, kept by azu/storage, see below |

| Modifier | Effect on the column |
| --- | --- |
| `unique` | `unique: true` |
| `index` | `index: true` |
| `required` | Accepted; NOT NULL is already the default |
| `ref:<table>` | Foreign key to `<table>` (`post_id:int64:ref:posts`) |

`user_id:references` and `post_id:belongs_to` derive the table from the name (`users`, `posts`). They add a foreign key and a `belongs_to` on the model.

### Uploaded files

`cover:attachment` is one file and `photos:attachments` several. Run [`azu storage:install`](../command-reference/azu-storage.md) first.

```bash
azu storage:install
azu g scaffold post title:string cover:attachment photos:attachments
azu db:migrate
```

- The model gets `has_one_attached :cover` and `has_many_attached :photos`, and the table no column.
- A web form has a file input for each. A new cover takes the place of the old one; each submit adds one photo. The page lists the files with a link to each.
- An API takes the files as `multipart/form-data` (`curl -F title=Hi -F cover=@a.png`) and answers `{filename, content_type, byte_size, path}` for each.
- The record and its files are saved in one transaction, and the files are deleted with the record.

With `--direct-uploads` the browser sends each file to the storage service itself, and the form only carries a signed id:

```bash
azu g scaffold post title:string cover:attachment --direct-uploads
```

- The form loads `/files/azu_storage.js`. Without JavaScript the files still come with the form.
- `POST /direct_uploads` (`src/endpoints/direct_uploads/create_endpoint.cr`) says where to send a file of up to 20 MB. It is written once, and yours to change.
- After `azu generate auth` only a signed-in user may upload. Without it **anyone may**: say in the endpoint who, before the app is public.
- A bucket needs a CORS rule for your pages: see "Upload straight to the storage service" in azu's documentation. This needs azu 1.36.0 or later.

Fields for files are never required, and any type up to azu's upload limit (10 MB) is taken: check the type in the service's `attach` when it matters. They cannot be used with `--spark` or `--inertia`.

{% hint style="warning" %}
Who has a file's address can read it without signing in. Show it only to people who may see the file.
{% endhint %}

## Realistic output

{% code title="generated files for azu g scaffold post title:string body:text published:bool" %}
```text
public/templates/blog/posts/     _form, edit_page, index_page, new_page, show_page  (.jinja)
public/templates/helpers/_sections.jinja  changed: a Posts link in the navigation
src/db/migrations/<version>_create_posts.cr
src/db/schema.cr                 changed: adds the posts table
src/endpoints/posts/             create, destroy, edit, index, new, show, update  _endpoint.cr
src/models/post.cr
src/pages/posts/                 edit, index, new, show  _page.cr
src/requests/posts/              create, destroy, edit, index, new, show, update  _request.cr
src/requests/predicates.cr
src/services/posts/              create, destroy, update  _service.cr
```
{% endcode %}

*The web scaffold writes 29 new files and changes `src/db/schema.cr` and the navigation. It writes no spec files.*

{% code title="src/models/post.cr" %}
```crystal
require "cql"

class Post
  include CQL::ActiveRecord::Model(Int64)
  db_context BlogDB, :posts

  property title : String
  property body : String
  property published : Bool
  property created_at : Time?
  property updated_at : Time?

  def initialize(@title : String, @body : String, @published : Bool)
  end
end
```
{% endcode %}

*The model declares columns and the table. Validation lives in the request, not here.*

{% code title="src/db/migrations/20261027205952_create_posts.cr" %}
```crystal
require "cql"

# Migration to create posts table
# Generated at 2026-10-27 20:59:52 UTC
class CreatePosts < CQL::Migration(20261027205952_i64)
  # `change` runs forward on `azu db:migrate` and is undone, last step first, on `azu db:rollback`.
  def change
    create_table :posts do
      primary :id, Int64, auto_increment: true
      text :title
      text :body, sql_type: :text
      boolean :published, default: false
      timestamps
    end
  end
end
```
{% endcode %}

*The same `table` block is declared in `src/db/schema.cr`, where the models find their columns; `azu db:migrate` regenerates that file from the database after it migrates. `azu db:rollback` undoes `change` (here: drops the table).*

{% code title="src/endpoints/posts/create_endpoint.cr" %}
```crystal
module Blog
  struct Posts::CreateEndpoint
    include Azu::Endpoint(Posts::CreateRequest, Azu::Response::Empty)

    post "/posts"

    def call : Azu::Response::Empty
      record = Posts::CreateService.new.call(create_request)
      redirect to: "/posts/#{record.id}", status: 303
    end
  end
end
```
{% endcode %}

*A write redirects with 303. One endpoint has one response type.*

{% code title="src/requests/posts/create_request.cr" %}
```crystal
module Blog
  struct Posts::CreateRequest
    include Azu::Request

    getter title : String
    getter body : String
    getter published : Bool = false

    validate title, presence: true
    validate body, presence: true
  end
end
```
{% endcode %}

*Non-nullable strings must be present. The boolean defaults to `false`.*

{% code title="src/services/posts/create_service.cr" %}
```crystal
module Blog
  class Posts::CreateService
    def call(request : Posts::CreateRequest) : Post
      record = Post.new(title: request.title, body: request.body, published: request.published)
      record.save!
      record
    end
  end
end
```
{% endcode %}

*The service saves the record. The endpoint only calls it and redirects.*

{% code title="public/templates/blog/posts/_form.jinja" %}
```jinja
<form action="{{ form_action }}" method="post" class="space-y-6">
  {{ csrf_tag | safe }}
  {% if form_method %}<input type="hidden" name="_method" value="{{ form_method }}">{% endif %}
  <label class="fieldset block space-y-2"><span class="fieldset-legend p-0">Title</span>
    <input class="input w-full" type="text" name="title" value="{{ post.title | e }}" required>
  </label>
  <label class="fieldset block space-y-2"><span class="fieldset-legend p-0">Body</span>
    <textarea class="textarea w-full" name="body" rows="6" required>{{ post.body | e }}</textarea>
  </label>
  <label class="flex cursor-pointer items-center gap-3 rounded-box border border-base-300 p-4">
    <input type="hidden" name="published" value="false">
    <input class="checkbox checkbox-primary" type="checkbox" name="published" value="true"{% if post.published %} checked{% endif %}>
    <span class="text-sm font-medium">Published</span>
  </label>
  <div class="flex flex-wrap gap-3 border-t border-base-300 pt-6">
    <button class="btn btn-primary" type="submit">Save</button>
    <a class="btn btn-ghost" href="/posts">Cancel</a>
  </div>
</form>
```
{% endcode %}

*The shared form partial for `new` and `edit`. Values are escaped with `| e`; the CSRF field is printed with `| safe` because the helper builds it.*

<details>

<summary>The update side and the API layout</summary>

Update is the same shape: `Posts::UpdateEndpoint` loads the record, `Posts::UpdateService` assigns each field that the PATCH carries, and the request declares every field optional with `validate title, given: true`.

With `--api-only`, the tree changes to `src/responses/posts/index_response.cr` and `show_response.cr` in place of `src/pages/`, and the templates go. The endpoints answer JSON, and `create` answers `201`.

</details>

## Do's and don'ts

{% hint style="warning" %}
With `--inertia`, what `Posts::RecordProps` lists is everything the browser receives: props are JSON in the page, readable by whoever loads it. Remove a getter there before you add a column that must stay on the server.
{% endhint %}

{% hint style="info" %}
**Pro tip:** run `azu g scaffold ... --dry-run` first. It lists every file and the lines in each, so you can see what `--skip` and `--api-only` leave out before anything is written.
{% endhint %}

{% hint style="success" %}
Commit or stash your work before you scaffold. Then the diff of `src/db/schema.cr` and the new files is the only thing to review.
{% endhint %}

{% hint style="warning" %}
Existing files are kept, not overwritten, unless you pass `--force`. A second `create_posts` migration is refused when `CreatePosts` already exists, so a scaffold for a resource you already have stops at the migration step. Remove the old files or pick another name.
{% endhint %}

{% hint style="warning" %}
Attribute types are checked here. A `title:foo` stops the run with `Unsupported attribute type 'foo'`. `id`, `created_at` and `updated_at` are left out because the model provides them.
{% endhint %}

{% hint style="danger" %}
`--force` overwrites the endpoints, services and pages you have edited since the last scaffold. Generate once, then change the files you own.
{% endhint %}

<details>

<summary>Related generators</summary>

- [Endpoint](endpoint.md), [Page](page.md), [Service](service.md) and [Request](request.md) are the single-layer generators the scaffold runs.
- [Migration](migration.md) adds columns to an existing table. Prefer it to scaffolding over a table you have already changed.
- [API resource](api-resource.md) is the same scaffold with the API layout.
- The command's own reference is in [azu generate](../command-reference/azu-generate.md).

</details>
