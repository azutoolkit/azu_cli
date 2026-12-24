---
description: Define a feature flag in the project's features initializer.
---

# Feature flag

`azu generate feature` defines a flag on azu's `azu/features`. The first flag writes
`src/initializers/features.cr`; later ones add a line to it.

## Overview & visual demo

<figure><img src="../assets/terminal-ui/12-generate-written.png" alt="azu generate after writing: the written files with line counts"><figcaption><p>After Enter, <code>azu g</code> lists the file it wrote and its line count.</p></figcaption></figure>

```mermaid
flowchart LR
  A["azu g feature new_checkout"] --> B["src/initializers/features.cr"]
  B --> C["Azu::Features.define :new_checkout"]
  C --> D["Azu::Features.active?(:new_checkout, for: account_id)"]
  C --> E["require_feature :new_checkout on an endpoint"]
```

{% hint style="warning" %}
The flag needs an azu release that has `azu/features` (1.6 or newer), which is what a new project requires. A
project generated earlier requires `~> 1.0.4`: there the command stops, says so and writes nothing. Set
`version: ">= 1.25.0, < 2.0"` for azu in `shard.yml`, run `shards update azu` and run it again.
{% endhint %}

## Quickstart & command syntax

```bash
azu g feature new_checkout
azu g feature beta_search --percentage 10
```

| Argument or option | Meaning | Default |
|---|---|---|
| `name` | Lower case letters, digits and underscores (`NewCheckout` becomes `new_checkout`) | required |
| `--percentage N` | On for N% of the accounts the flag is asked about, 0 to 100 | off for everyone |

It refuses a flag the initializer already defines.

## Realistic output

{% code title="src/initializers/features.cr" %}
```crystal
# Feature flags. A flag is off until it is turned on:
#
#   Azu::Features.enable(:name)              # for everyone
#   Azu::Features.enable(:name, for: 42)     # for one account
#   Azu::Features.rollout(:name, 10)         # for 10% of the accounts asked about
#   FEATURE_NAME=true                        # in the environment, whatever was switched
#
# Ask with `Azu::Features.active?(:name, for: id)`, `require_feature :name` on an endpoint, or
# `{% if feature("name") %}` in a template. With several nodes, keep the switches in Redis:
#
#   Azu::CONFIG.features.store = Azu::Features::Store::Redis.new
require "azu/features"

Azu::Features.define :new_checkout
Azu::Features.define :beta_search, percentage: 10
```
{% endcode %}

Ask the flag:

```crystal
Azu::Features.active?(:new_checkout, for: account_id)
```

On an endpoint, `require_feature :new_checkout` answers `404` while the flag is off. In a template,
`{% if feature("new_checkout") %}`. Turn a flag on with `Azu::Features.enable(:new_checkout)`, or for every
node at once with `FEATURE_NEW_CHECKOUT=true` in the environment.

## Do's and don'ts

{% hint style="success" %}
Do delete a flag's definition and its checks once the feature is on for everyone.
{% endhint %}

{% hint style="danger" %}
Don't use a flag as an access check. A flag decides what is shown or tried; who may do something is a policy.
{% endhint %}

## See also

- [Feature flags reference](https://github.com/azutoolkit/azu/blob/master/docs/reference/api/features.md)
