---
description: Generate an Azu::Policy that says who may do what with one record, and answers no until you write a rule.
---

# Policy

`azu generate policy` writes the rules for one model: who may see, change or delete a record. An endpoint asks the
policy before it acts, and a person or an AI agent without the right gets a 403.

## Overview & visual demo

<figure><img src="../assets/terminal-ui/12-generate-written.png" alt="azu generate after writing: the written files with line counts"><figcaption><p>After Enter, <code>azu g</code> lists the files it wrote and their line counts.</p></figcaption></figure>

```mermaid
flowchart LR
  A["azu g policy Post update destroy"] --> B["src/policies/post_policy.cr"]
  A --> C["spec/policies/post_policy_spec.cr"]
  B --> D["authorize post, PostPolicy, :update?"]
  D --> E["403 unless the answer is yes"]
```

{% hint style="warning" %}
It needs azu 1.25 or newer, which a new project requires. In an older project the command stops, says so and writes
nothing: set `version: ">= 1.25.0, < 2.0"` for azu in `shard.yml`, run `shards update azu` and run it again.
{% endhint %}

## Quickstart & command syntax

```bash
azu g policy Post update destroy --owner user_id
```

| Argument or option | Meaning | Default |
|---|---|---|
| `name` | A model in `src/models` | required |
| `questions` | One method each: `update` becomes `update?` | `show update destroy` |
| `--owner COLUMN` | Answer yes to the person whose id is in this column | every answer is no |
| `--force` | Replace a policy that exists | off |

Ask it in an endpoint. In a project with [authentication](auth.md), `SessionPrincipal` makes the signed-in user the
principal the policy is asked about:

```crystal
struct Posts::UpdateEndpoint
  include Azu::Endpoint(Posts::UpdateRequest, Azu::Response::Empty)
  include SessionPrincipal

  patch "/posts/:id"

  def call : Azu::Response::Empty
    post = Post.find!(params.path["id"].to_i64)
    authorize post, PostPolicy, :update? # 401 when nobody is signed in, 403 when the answer is no
    # ...
  end
end
```

Without generated authentication, set `c.auth.authenticate` to your own authenticator; the command says so.

## Realistic output

```text
src/policies/post_policy.cr
spec/policies/post_policy_spec.cr
src/middleware/session_principal.cr    once, in a project with azu generate auth
src/<project>.cr                       one require, once
```

{% code title="src/policies/post_policy.cr" %}
```crystal
module Blog
  # Who may do what with one post. An endpoint asks:
  #
  #   authorize post, PostPolicy, :update?   # 403 unless the answer is yes
  #   allowed?(post, PostPolicy, :update?)   # the answer itself
  #
  # `principal` asks and `record` is the post. There are also `role?(:admin)`, and `agent?` and
  # `human?`, which tell an AI agent from a person.
  struct PostPolicy
    include Azu::Policy(::Post)

    def update? : Bool
      owner?
    end

    def destroy? : Bool
      owner?
    end

    # The person the record belongs to. An agent has an id of its own, so it is never the owner.
    private def owner? : Bool
      human? && record.user_id.to_s == principal.id
    end
  end
end
```
{% endcode %}

{% code title="src/middleware/session_principal.cr" %}
```crystal
module Blog
  # Makes the signed-in user the principal of an endpoint, so that `authorize` and `allowed?` can ask a policy
  # about them. Include it after `Azu::Endpoint`:
  #
  #   include Azu::Endpoint(...)
  #   include SessionPrincipal
  #
  # The principal's id is the user's id as text. Roles go here when users have some:
  # `Azu::Auth::Identity.new(user.id.to_s, user.email, [user.role])`.
  module SessionPrincipal
    include Authentication

    private def principal? : Azu::Auth::Principal?
      current_user.try { |user| Azu::Auth::Identity.new(user.id.to_s, user.email) }
    end

    private def principal! : Azu::Auth::Principal
      principal? || raise Azu::Response::AuthenticationError.new
    end
  end
end
```
{% endcode %}

## Do's and don'ts

{% hint style="success" %}
Do ask with the record you loaded, right before you change it. A hidden button is not a rule.
{% endhint %}

{% hint style="danger" %}
Don't expect the policy to work on its own: an endpoint that never calls `authorize` lets everyone through.
{% endhint %}

## See also

- [Authentication](auth.md)
- [MCP tool](mcp-tool.md)
