---
description: Generate a TypeScript client of your app, with a typed method per endpoint, from the endpoints it declares.
---

# TypeScript client

`azu generate client` writes one TypeScript file your frontend can call the app with: the types of your requests and
responses, and a method per endpoint. It needs no npm package.

## Overview & visual demo

<figure><img src="../assets/terminal-ui/12-generate-written.png" alt="azu generate after writing: the written files with line counts and the azu undo reminder"><figcaption><p>Like every generator, it lists what it wrote. <code>azu undo</code> reverts it.</p></figcaption></figure>

```mermaid
flowchart LR
  A["Endpoints, requests, responses"] -->|"azu generate client"| B["frontend/api/client.ts"]
  B --> C["await api.posts.show({ id: 1 })"]
  A -->|"changed since?"| D["azu generate client --check: exit 1"]
```

## Quickstart & command syntax

```bash
azu generate client                          # writes frontend/api/client.ts
azu generate client --output web/src/api.ts  # another file of the project
azu generate client --check                  # exit 1 when the file is out of date, for CI
```

The class is named after the app: `BlogClient` for `blog`.

```typescript
import { BlogClient, ValidationError } from "./api/client";

const api = new BlogClient();

const posts = await api.posts.index();
const post = await api.posts.create({ title: "Hello", body: "First post" });
await api.posts.update({ id: post.id!, title: "Hello again" });

try {
  await api.posts.create({ title: "", body: "" });
} catch (error) {
  if (error instanceof ValidationError) console.log(error.errors.title);
}
```

| Option | Meaning | Default |
| --- | --- | --- |
| `--output PATH` | The `.ts` file to write, inside the project | `frontend/api/client.ts` |
| `--check` | Compare with the file and write nothing: exit `0` when it is current, `1` when not | off |
| `--dry-run` | Show the changes, write nothing | off |
| `--yes` | Write without asking | off |
| `--force` | Overwrite a file this command did not write | off |

The command compiles the app to read its endpoints, so the app has to build. Run it again after you change an endpoint.

## What a method looks like

- **Its name** is the endpoint's: `Blog::Posts::ShowEndpoint` is `api.posts.show`. An endpoint outside a namespace is a
  method of the client itself.
- **Its argument** is one object with the fields of the request contract. The client puts each in the path, the query or
  the JSON body, where the app reads it. A field that is nilable or has a default may be left out.
- **Its result** is the response, a string for text and HTML, or nothing for `204`.
- **A second argument** takes `headers` and an `AbortSignal` as `signal`.

## Realistic output

For the `Post` of `azu generate api_resource Post title:string body:text`:

{% code title="frontend/api/client.ts (part)" %}
```typescript
export interface PostsShowResponse {
  body: string;
  id?: number | null;
  title: string;
}

/** The argument of `posts.create`. */
export interface PostsCreateInput {
  body: string;
  title: string;
}

export class BlogClient {
  readonly posts = {
    /** POST /posts */
    create: (input: PostsCreateInput, options?: RequestOptions): Promise<PostsShowResponse> =>
      this.#send("POST", "/posts", { expect: "json", json: { body: input.body, title: input.title } }, options),
  };
}
```
{% endcode %}

*The types carry the names of your classes. Only what an endpoint uses is written.*

## Options of the client

| Option | Meaning | Default |
| --- | --- | --- |
| `baseUrl` | Where the app is | the page's own origin |
| `token` | Sent as `Authorization: Bearer`. A string, or a function (also async) asked for each request | none |
| `csrf` | Sent as `X-CSRF-TOKEN` with every write. A string, a function, or `false` | the page's `csrf-token` meta tag, to its own origin only |
| `credentials` | `"include"` sends cookies to another origin too | `"same-origin"` |
| `headers` | Sent with every request | none |
| `fetch` | Used in place of the global `fetch`, in a test for example | `fetch` |

With session cookies, print `{{ csrf_meta() }}` in the `<head>` of the layout, and the client finds the token. The layouts of
`azu new --frontend` have it.

## Errors

Every answer that is not a success throws an `ApiError` with `status`, `body` and `headers`. A `422` throws a
`ValidationError`, which also has `errors`: the messages by field name. An endpoint that should answer JSON and does not, for
example because a sign-in page came back, throws an `ApiError` too.

## Methods that return `unknown`

The client only claims what the app declares. When a response is not `JSON::Serializable`, its method returns `unknown`,
and the command lists it:

```text
1 of 6 methods return unknown, because the document does not describe the response (it is not JSON::Serializable): posts.index (GET /posts)
```

To give it a type, include `JSON::Serializable` in the response, or declare what it renders:

```crystal
struct IndexResponse
  include Azu::Response

  def self.openapi_type : Array(PostView).class
    Array(PostView)
  end

  def initialize(@posts : Array(PostView))
  end

  def render : String
    @posts.to_json
  end
end
```

{% hint style="info" %}
Lists are described by azu releases after 1.31.0. With an older one, the `index` of an API scaffold returns `unknown`:
run `shards update azu`, then this command.
{% endhint %}

## Limits

- An `Int64` above 9007199254740991 loses digits, because a JavaScript number cannot hold it. Send such an id as a string.
- Times are ISO 8601 strings, not `Date` objects.
- WebSocket channels, event streams and file uploads are not in the client. A resource with `attachment` fields still has its
  methods: they send the other fields, and the answer has the files with their addresses. Send the files with a
  `multipart/form-data` request of your own.

## Do's and don'ts

{% hint style="success" %}
Do commit the file and run `azu generate client --check` in CI, so a changed endpoint cannot leave the frontend behind.
{% endhint %}

{% hint style="danger" %}
Don't edit the file: the next run replaces it. Put your own code in a file that imports it.
{% endhint %}

## See also

- [API resource](api-resource.md)
- [azu openapi](../command-reference/azu-openapi.md)
- [azu generate](../command-reference/azu-generate.md)
