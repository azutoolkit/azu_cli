---
description: Define a feature flag in the project's features initializer.
---

# Feature flag

`azu generate feature` defines a flag on azu's `azu/features`. The first flag writes
`src/initializers/features.cr`; later ones add a line to it. It needs an azu release that has `azu/features`;
with an older one installed the command stops and says so.

```bash
azu g feature new_checkout
azu g feature beta_search --percentage 10
```

| Argument | Meaning |
|---|---|
| name | lower case letters, digits and underscores (`NewCheckout` becomes `new_checkout`) |
| `--percentage N` | on for N% of the accounts the flag is asked about, 0 to 100 |

It refuses a flag the initializer already defines.

## What it writes

```crystal
require "azu/features"

Azu::Features.define :new_checkout
Azu::Features.define :beta_search, percentage: 10
```

## Use the flag

```crystal
Azu::Features.active?(:new_checkout, for: account_id)
```

On an endpoint, `require_feature :new_checkout` answers `404` while the flag is off. In a template,
`{% if feature("new_checkout") %}`. Turn a flag on with `Azu::Features.enable(:new_checkout)`, or for every
node at once with `FEATURE_NEW_CHECKOUT=true` in the environment.

## See also

- [Feature flags reference](https://github.com/azutoolkit/azu/blob/master/docs/reference/api/features.md)
