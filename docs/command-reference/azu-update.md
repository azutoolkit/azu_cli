---
description: Update the Azu CLI in place to its latest release, or to a release you name, without cloning or building it yourself.
---

# azu update

## Overview & visual demo

`azu update` replaces the installed `azu` with the latest release. It downloads the binary built for your system, checks it, and swaps it in. When anything fails, the `azu` you have stays as it was.

<figure><img src="../assets/terminal-ui/18-version.png" alt="The azu version card, which shows the installed version"><figcaption><p>No screenshot of <code>azu update</code> yet; this is <code>azu version</code>, which shows the version you have.</p></figcaption></figure>

```mermaid
flowchart LR
  A["azu update"] --> B{"Newer release?"}
  B -->|no| C["Nothing to do"]
  B -->|yes| D{"Binary for this system?"}
  D -->|yes| E["Download, compare with SHA256SUMS"]
  D -->|no| F["Build the release from source"]
  E --> G["Run it once: is it the right version?"]
  F --> G
  G --> H["Replace the installed azu"]
```

## Quickstart & command syntax

```bash
azu update                    # the latest release
azu update --check            # only say whether there is one
azu update --version 0.1.90   # this release, newer or older
sudo azu update               # when azu is in a system directory such as /usr/local/bin
```

| Option | Meaning |
| --- | --- |
| `--check` | Say whether a newer release exists, and change nothing |
| `--version VERSION` | Install this release. Also the way back to an older one |
| `--source` | Build the release from source, even if it has a binary for this system |
| `--force` | Install the release again when it is the installed one |
| `--json` | Print one JSON document on stdout |
| `--help` | Show the help |

Exit codes: `0` updated, nothing to update, or `--check` answered; `1` the update failed; `2` invalid usage.

It needs `curl`. Releases have binaries for these systems:

| System | Archive |
| --- | --- |
| Linux, x86_64 | `azu-linux-x86_64.tar.gz`, any distribution |
| Linux, arm64 | `azu-linux-arm64.tar.gz`, any distribution |
| macOS 15 or newer, Apple Silicon | `azu-darwin-arm64.tar.gz` |
| macOS 15 or newer, Intel | `azu-darwin-x86_64.tar.gz` |

Anywhere else, and for releases older than the first one with binaries, it builds from source. That needs `git`, Crystal and `shards`, and takes a few minutes.

## Realistic output

{% code title="terminal: azu update --check" %}
```text
azu 0.1.90 is available (you have 0.1.84). Run: azu update
```
{% endcode %}

{% code title="terminal: azu update --check --json" %}
```json
{"v":1,"current":"0.1.84","latest":"0.1.90","target":"0.1.90","update_available":true,"updated":false,"method":null,"path":null}
```
{% endcode %}

*After an update `updated` is `true`, `method` is `binary` or `source`, and `path` is the file that was replaced. With `--version`, `latest` is `null`.*

{% code title="terminal: azu update, without permission to write there" %}
```text
ERROR: /usr/local/bin is not writable by you. Run: sudo /usr/local/bin/azu update
```
{% endcode %}

*This is checked before anything is downloaded.*

## Do's and don'ts

{% hint style="info" %}
**Pro tip:** on a terminal, other commands end with one line when a newer release exists. They ask GitHub at most once a day, in the background, and send nothing about you or your project. Set `AZU_NO_UPDATE_CHECK=1` to turn it off. It is always off in CI, on a pipe and with `--json`.
{% endhint %}

{% hint style="success" %}
In a script or an image, name the release: `azu update --version 0.1.90` gives the same `azu` every time.
{% endhint %}

{% hint style="warning" %}
It updates the CLI only. The azu, cql and joobq of a project are its shards: change those with `shards update` in the project.
{% endhint %}

{% hint style="danger" %}
If a download does not match its checksum, nothing is installed. Try once more, and report it if it happens again. Do not work around it.
{% endhint %}

<details>

<summary>azu runs from a source checkout</summary>

After `make link`, `azu` is the `bin/azu` of your clone, and `azu update` leaves it alone. Update it there:

```bash
git pull && shards install && make build
```

</details>

<details>

<summary>What the checksum covers</summary>

`SHA256SUMS` is a file of the same release. It catches a damaged or altered download. It is not a signature, so it cannot tell whether the release itself was published by the Azu Toolkit.

</details>
