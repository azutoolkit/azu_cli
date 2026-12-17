---
description: Generate an HTTP::Handler for authentication, authorization, rate limiting, CORS, logging or your own logic, and what each one does as generated.
---

# Middleware

`azu g middleware` writes one `HTTP::Handler` class to `src/middleware/<name>_middleware.cr`. `--type` picks the skeleton: `authentication` (the default), `authorization`, `logging`, `cors`, `rate_limiting` or `custom`. Any other value is refused with exit code 2. Every skeleton compiles as generated and fails closed: nothing passes an authentication or authorization handler until you configure it. The generator doesn't register the handler for you.

## Overview & visual demo

Generate middleware for behavior that belongs around HTTP requests. Keep its ordering explicit, and let application endpoints retain ownership of business logic.

<figure><img src="../assets/terminal-ui/10-generate-menu.png" alt="The azu generate menu, with middleware listed as an HTTP handler"><figcaption><p><code>azu g</code> lists <code>middleware</code> as an HTTP handler. Pick it, then give it a name and a type.</p></figcaption></figure>

```mermaid
flowchart LR
  A["Request"] --> B{"public_path?"}
  B -->|yes| C["call_next"]
  B -->|no| D["skeleton logic, may answer and return"]
  D --> C
  C --> E["next handler in the chain"]
```

## Quickstart & command syntax

```bash
azu g middleware Api
azu g middleware Authorization --type authorization
azu g middleware RateLimit --type rate_limiting
azu g middleware Cors --type cors
```

{% tabs %}
{% tab title="Authentication" %}
```bash
azu g middleware Authentication                       # --type authentication is the default
```
{% endtab %}

{% tab title="Rate limit" %}
```bash
azu g middleware RateLimit --type rate_limiting       # writes rate_limit_middleware.cr, class RateLimitMiddleware
```
{% endtab %}

{% tab title="Dry run" %}
```bash
azu g middleware Authentication --dry-run             # list the file and its diff, write nothing
```
{% endtab %}
{% endtabs %}

| Part           | Meaning                                                                                      | Default          |
| -------------- | -------------------------------------------------------------------------------------------- | ---------------- |
| `name`         | CamelCase name (letters and digits). The class is `<Name>Middleware`; a `Middleware` suffix is not doubled. Anything else is refused | required         |
| `--type`       | `authentication`, `authorization`, `logging`, `cors`, `rate_limiting` or `custom`. Anything else is a usage error | `authentication` |
| `--force`      | Overwrite an existing file without asking                                                    | off              |
| `--dry-run`    | List files and diffs, write nothing                                                          | off              |

## Realistic output

{% code title="generated files" %}
```text
src/middleware/api_middleware.cr
```
{% endcode %}

{% code title="src/middleware/api_middleware.cr" %}
```crystal
require "crypto/subtle"

# Answers 401 unless the request carries `Authorization: Bearer <token>` with the token in API_TOKEN.
#
# One shared token suits a service-to-service API. For people, use sessions: `azu generate auth`.
# The token is read once, when the handler is built: the environment value, a random one outside
# production (so nothing passes until you set it), an error in production.
class ApiMiddleware
  include HTTP::Handler

  PUBLIC_PATHS = ["/health"]

  def initialize(@token : String = Azu::Env.secret("API_TOKEN"))
  end

  def call(context : HTTP::Server::Context)
    return call_next(context) if public_path?(context.request.path)
    return call_next(context) if authenticated?(context.request)

    context.response.status = HTTP::Status::UNAUTHORIZED
    context.response.headers["WWW-Authenticate"] = "Bearer"
    context.response.content_type = "application/json"
    context.response.print({error: "Authentication required"}.to_json)
  end

  # Compared in constant time; the token is never read from the query string, which ends up in logs.
  private def authenticated?(request : HTTP::Request) : Bool
    header = request.headers["Authorization"]?
    return false unless header && header.starts_with?("Bearer ")

    Crypto::Subtle.constant_time_compare(header.lchop("Bearer "), @token)
  end

  # A path is public when it is one of PUBLIC_PATHS or below one ("/assets" covers "/assets/app.css",
  # not "/assets-private").
  private def public_path?(path : String) : Bool
    PUBLIC_PATHS.any? { |public| path == public || path.starts_with?(public.rchop("/") + "/") }
  end
end
```
{% endcode %}

*`azu g middleware Api` as generated: a bearer token read from `API_TOKEN`, compared in constant time.*

## What each type does

| Type | As generated | You configure |
| --- | --- | --- |
| `authentication` | 401 unless `Authorization: Bearer <token>` matches | `<NAME>_TOKEN` in the environment (`Azu::Env.secret`: required in production, random elsewhere) |
| `authorization` | 403 for every request outside `PUBLIC_PATHS` | the body of `allowed?` |
| `logging` | one `Log.info` line per request: method, path, status, duration | `PUBLIC_PATHS`, the paths left out |
| `cors` | allows the origins in `<NAME>_ORIGINS` and echoes the one that asked; none when unset | `<NAME>_ORIGINS`, `METHODS`, `HEADERS` |
| `rate_limiting` | 429 with `Retry-After` after `LIMIT` requests per `PERIOD` per client address, counted in the process | `LIMIT`, `PERIOD` |
| `custom` | calls the next handler | everything |

`<NAME>` is the snake_case name in capitals: `Api` reads `API_TOKEN`, `PublicCors` reads `PUBLIC_CORS_ORIGINS`.

## Do's and don'ts

{% hint style="info" %}
**Pro tip:** the name is the class, so `RateLimit --type rate_limiting` gives `RateLimitMiddleware` in `rate_limit_middleware.cr`.
{% endhint %}

{% hint style="success" %}
Register the handler in `def self.handlers` in `src/<app>.cr`. The generator doesn't add it, so a middleware file on its own does nothing. Order matters: put it before the handlers it should guard.
{% endhint %}

{% hint style="warning" %}
`PUBLIC_PATHS` matches whole segments: `"/assets"` covers `/assets/app.css` and not `/assets-private`. Don't add `"/"`: it would make only the root public, which is rarely what an authentication handler wants to skip.
{% endhint %}

{% hint style="warning" %}
The `rate_limiting` counters live in one process and key on the socket's address. With several processes, or behind a proxy, use `Azu::Handler::Throttle` instead.
{% endhint %}

{% hint style="danger" %}
The `authentication` type is one shared token, which suits a service-to-service API. For people signing in, use `azu generate auth`.
{% endhint %}
