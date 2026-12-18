---
description: Generate sign up, sign in, sign out and a protected account page for a web app, with an encrypted session cookie and login throttling.
---

# Authentication

`azu g auth` writes a complete session-cookie login for a web project: a `User` model and its migration, registration, sign in, sign out and an `/account` page that needs a signed-in user. Passwords are bcrypt digests and the session is an encrypted cookie, so there is no extra service to run. Sign-in and sign-up are throttled by code the generator writes. API projects are refused.

## Overview & visual demo

Generate authentication endpoints, forms, and supporting services. The generated session and telemetry hooks report verified lifecycle outcomes to Sessions when the installed Azu version supports them.

<figure><img src="../assets/terminal-ui/10-generate-menu.png" alt="The azu generate menu listing auth as session authentication and joobq as JoobQ setup"><figcaption><p><code>azu g</code> lists <code>auth</code> as session authentication. The command takes no name.</p></figcaption></figure>

```mermaid
flowchart LR
  A["GET /register"] --> B["POST /register"]
  B --> C["GET /login"]
  C --> D["POST /login (throttled)"]
  D -->|valid| E["Session cookie, new id"]
  D -->|invalid| C
  E --> F["GET /account"]
  F --> G["DELETE /logout"]
  G --> C
```

## Quickstart & command syntax

```bash
azu g auth
azu db:migrate
azu serve
```

{% tabs %}
{% tab title="Run" %}
```bash
azu g auth
```

Takes no name. It writes the files listed below and wires the session handler into the app file.
{% endtab %}

{% tab title="Run again" %}
```bash
azu g auth      # refused: the files it would write already exist
```

It refuses to run when a `User` model, `src/initializers/session.cr`, the auth endpoints or a `create_users` migration already exist (a scaffold named `User` counts). Remove those, or add the handler by hand.
{% endtab %}
{% endtabs %}

| Option | Meaning | Default |
| --- | --- | --- |
| `--strategy session` | The only accepted strategy. Any other value is refused | `session` |
| `--social PROVIDERS` | Adds social sign-in for a comma-separated list of `github`, `google`, `microsoft`, `discord`, see [Social sign-in](#social-sign-in) | off |
| `--dry-run` | List the files, write nothing | off |
| `--yes` | Write without asking (a terminal still shows the preview) | off |

Once it has run, the routes are:

| Route | Endpoint | Note |
| --- | --- | --- |
| `GET /register` | `Registrations::NewEndpoint` | sign-up form |
| `POST /register` | `Registrations::CreateEndpoint` | throttled, `303` back to `/login` |
| `GET /login` | `Sessions::NewEndpoint` | sign-in form |
| `POST /login` | `Sessions::CreateEndpoint` | throttled, `303` to `/account` |
| `DELETE /logout` | `Sessions::DestroyEndpoint` | clears the session |
| `GET /account` | `Account::ShowEndpoint` | signed out: `303` to `/login` |

The endpoints live in your app's module, so `Blog::Sessions::CreateEndpoint` in an app called `blog`.

## Realistic output

{% code title="generated files for azu g auth in a blog project" %}
```text
.env                                  changed: SESSION_SECRET line added (git-ignored)
src/blog.cr                           changed: session handler added after RequestId
src/db/migrations/<version>_create_users.cr
src/db/schema.cr                      changed: adds the users table
src/endpoints/account/                show_endpoint.cr
src/endpoints/registrations/          new_endpoint.cr, create_endpoint.cr
src/endpoints/sessions/               new_endpoint.cr, create_endpoint.cr, destroy_endpoint.cr
src/initializers/session.cr
src/middleware/authentication.cr
src/models/user.cr
src/pages/account/, registrations/, sessions/
src/requests/account/, registrations/, sessions/, bytesize_predicate.cr
src/services/auth_telemetry.cr, auth_throttle.cr
spec/services/auth_throttle_spec.cr
public/templates/blog/account/, registrations/, sessions/   (.jinja)
public/templates/helpers/_sections.jinja   changed: an Account link in the navigation
```
{% endcode %}

*The layout of a generated login. The file names follow the same `Blog::<Plural>::<Action><Layer>` scheme as the scaffold.*

{% code title="src/models/user.cr" %}
```crystal
require "cql"

class User
  include CQL::ActiveRecord::Model(Int64)
  db_context BlogDB, :users

  property email : String
  property password_digest : String
  property created_at : Time?
  property updated_at : Time?

  def initialize(@email : String, @password_digest : String)
  end
end
```
{% endcode %}

*The user has an email and a bcrypt digest. There is no password column.*

{% code title="src/db/migrations/20261027210012_create_users.cr" %}
```crystal
require "cql"

# Migration to create users table
# Generated at 2026-10-27 21:00:12 UTC
class CreateUsers < CQL::Migration(20261027210012_i64)
  # `change` runs forward on `azu db:migrate` and is undone, last step first, on `azu db:rollback`.
  def change
    create_table :users do
      primary :id, Int64, auto_increment: true
      text :email, unique: true
      text :password_digest
      timestamps
    end
  end
end
```
{% endcode %}

*The email is unique. The table is also declared in `src/db/schema.cr`, which `azu db:migrate` then regenerates from the database. `azu db:rollback` drops the table again.*

{% code title="src/initializers/session.cr" %}
```crystal
# Written by `azu generate auth`: `azu session:setup` leaves this file alone.
require "session"

# The session lives in an encrypted cookie, so it works behind any number of processes.
class UserSession < Session::Base
  property user_id : Int64? = nil

  def authenticated? : Bool
    !user_id.nil?
  end
end

Session.use_store(Session::CookieStore(UserSession))

Session.configure do |config|
  # SESSION_SECRET comes from the environment or the git-ignored .env. Development falls back to a random key
  # per process, which signs users out on every restart; production refuses to boot without it.
  config.secret = Azu::Env.secret("SESSION_SECRET")
  config.session_key = "blog_session"

  # The session shard sets the cookie flags itself: Secure, HttpOnly, SameSite=Strict (browsers keep a
  # Secure cookie over plain http only on localhost). It expires with the session timeout.
  # The cookie store keeps the session in the browser: signing out clears that cookie, but a copy of
  # it stays valid until it expires. Shorten the timeout, or switch to Session::RedisStore, if you
  # need server-side revocation.
  config.timeout = 8.hours
  config.store = Session::CookieStore(UserSession).new
end

{% if @top_level.has_constant?("Azu") && Azu.has_constant?("Dev") && Azu::Dev.has_constant?("IntegrationEvents") %}
  Azu::Dev::IntegrationEvents.sessions("cookie")
{% end %}
```
{% endcode %}

*The cookie store and its settings. The secret is read from the environment or `.env`, never written here.*

{% code title="src/endpoints/sessions/create_endpoint.cr" %}
```crystal
require "../../services/auth_telemetry"

module Blog
  struct Sessions::CreateEndpoint
    include Azu::Endpoint(Sessions::CreateRequest, Azu::Response::Empty)
    include Authentication

    post "/login"

    def call : Azu::Response::Empty
      email = create_request.email.strip.downcase
      throttle_login!(email)
      unless user = authenticate(email, create_request.password)
        AzuAuthTelemetry.record("sign-in", "rejected")
        Session.session.flash["error"] = "Invalid email or password"
        return redirect to: "/login", status: 303
      end

      Session.session.current_session.user_id = user.id
      Session.session.regenerate_id # a new session id, so a planted one is worthless (session fixation)
      AzuAuthTelemetry.record("sign-in", "accepted")
      redirect to: "/account", status: 303
    rescue ex : Azu::Response::RateLimitError
      AzuAuthTelemetry.record("sign-in", "throttled")
      raise ex
    end
  end
end
```
{% endcode %}

*Sign in throttles first, then checks the password. A wrong email and a wrong password get the same answer.*

<details>

<summary>Throttling: limits and settings</summary>

Sign-in and sign-up count attempts in `Blog::AuthThrottle` (`src/services/auth_throttle.cr`): a fixed window per key, kept in memory. An attempt over the limit answers `429` with a `Retry-After` header and is not processed.

| Environment variable | Default | Counts |
| --- | --- | --- |
| `AUTH_THROTTLE_LOGIN` | 5 | sign-in per client address and email |
| `AUTH_THROTTLE_ADDRESS` | 20 | sign-in per client address, any email |
| `AUTH_THROTTLE_REGISTER` | 5 | sign-up per client address |
| `AUTH_THROTTLE_WINDOW` | 60 | seconds in a window |
| `AUTH_THROTTLE_TRUST_PROXY` | unset | `true` takes the client address from the last `X-Forwarded-For` entry |

- There is no counter per email alone. Otherwise anyone could lock a known account out by failing from their own address.
- Behind a reverse proxy every client shares the sign-up limit unless `AUTH_THROTTLE_TRUST_PROXY=true`. Set it only when exactly one proxy you run sits in front of the app.
- Counters are per process and reset on restart.

</details>

<details>

<summary>Passwords, sessions and what is not generated</summary>

- Sign-up accepts 8 to 72 characters and at most 72 bytes. Sign-in rejects more than 72 bytes. bcrypt reads no more than 72.
- Signing in gives the session a new id. Signing out discards it.
- The email is stripped and downcased. An unknown email costs the same bcrypt check as a wrong password.
- `SESSION_SECRET` is generated into the git-ignored `.env`. Production refuses to boot without it.
- Not generated: JWT or OAuth, roles and permissions, password reset, email confirmation.

</details>

## Social sign-in

```bash
azu generate auth --social github,google
```

Run it with the first `azu generate auth`, or later in a project that already has authentication: then it
adds only the social part. The OAuth flow is [Authly](https://github.com/azutoolkit/authly)'s (signed state,
PKCE, verified ID tokens, the flow bound to the browser that started it); the command writes the wiring.

| Written or changed | What it is |
|---|---|
| `src/services/social_auth.cr` | Which user an identity signs in as, the sign-in, and Authly's configuration |
| `src/endpoints/social/` | `GET /auth/:provider` and `GET /auth/:provider/callback` |
| `src/models/identity.cr` and its migration | A user's `(provider, uid)`, unique |
| `shard.yml` | The `authly` dependency (`~> 2.0`): run `shards install` |
| `.env.example`, `.env` | `APP_URL`, `SOCIAL_AUTH_SECRET` and each provider's `<PROVIDER>_CLIENT_ID` and `_CLIENT_SECRET` |
| The sign-in page | A "Continue with ..." button per provider |

A provider is on once its client id and secret are set. Register `APP_URL/auth/<provider>/callback` as the
redirect address with the provider.

Who signs in as whom:

- An identity seen before signs in as its user.
- A new identity with a verified email that no user has creates a user.
- A new identity whose email belongs to a user is sent back to the sign-in page. It is not joined to that
  account: whoever controls the address at the provider would own it.

{% hint style="info" %}
Sign in with Apple is not offered: Apple answers with a cross-site `POST`, which the CSRF handler and the
session cookie (`SameSite=Strict`) both refuse.
{% endhint %}

## Do's and don'ts

{% hint style="success" %}
Run `azu db:migrate` and then `azu serve` straight after generating. The `SESSION_SECRET` is already in `.env`, so the app boots without more setup.
{% endhint %}

{% hint style="info" %}
**Pro tip:** protect another page by including `Authentication` in its endpoint and calling `current_user`. Copy the `/account` endpoint's guard.
{% endhint %}

{% hint style="warning" %}
The cookie store keeps the session in the browser. Signing out clears that cookie, but a copy taken earlier stays valid until the 8-hour timeout. For server-side revocation, shorten the timeout or move to `Session::RedisStore`.
{% endhint %}

{% hint style="warning" %}
The throttle counts live in the process. Several processes each allow the limit, and a restart forgets the counts. Share a store if that matters for your deployment.
{% endhint %}

{% hint style="danger" %}
Don't commit `.env`, and don't put `SESSION_SECRET` in code. Set it in your host's environment for production. A leaked secret lets anyone forge a session.
{% endhint %}
