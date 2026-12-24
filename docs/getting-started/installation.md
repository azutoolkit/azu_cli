---
description: Install the Azu CLI binary or build it from source, keep it up to date, and add shell completion.
---

# Installation

Azu CLI is one binary. Download it from a release, or build it from source with Crystal. After that, [`azu update`](../command-reference/azu-update.md) keeps it current. There is no Homebrew formula yet.

## Overview & visual demo

Install Crystal and Azu CLI, then verify both versions before creating a project. The CLI and generated applications require Crystal 1.22.1 or newer.

<figure><img src="../assets/terminal-ui/18-version.png" alt="azu version card"><figcaption><p>Done: <code>azu version</code> on a color terminal, with the Azu, CQL and JoobQ versions of the project you're in.</p></figcaption></figure>

```mermaid
flowchart LR
  A["Install Crystal 1.22.1+"] --> B["Download the release binary"]
  A --> C["Or clone azu_cli and make install"]
  B --> D["azu version"]
  C --> D
  D --> E["Later: azu update"]
```

## Quickstart & command syntax

### 1. Crystal

{% tabs %}
{% tab title="macOS" %}
```bash
brew install crystal sqlite
```
{% endtab %}

{% tab title="Ubuntu / Debian" %}
Follow the [official instructions](https://crystal-lang.org/install/), then:

```bash
sudo apt install libsqlite3-dev libevent-dev libssl-dev libxml2-dev libyaml-dev libgmp-dev
```
{% endtab %}

{% tab title="Arch" %}
```bash
sudo pacman -S crystal shards sqlite
```
{% endtab %}
{% endtabs %}

### 2. The CLI

{% tabs %}
{% tab title="Release binary" %}
```bash
os=$(uname -s | tr A-Z a-z); cpu=$(uname -m); [ "$cpu" = aarch64 ] && cpu=arm64
curl -fLO "https://github.com/azutoolkit/azu_cli/releases/latest/download/azu-$os-$cpu.tar.gz"
tar -xzf "azu-$os-$cpu.tar.gz" azu
mkdir -p ~/.local/bin
install -m 755 azu ~/.local/bin/azu
```

`~/.local/bin` must be on your `PATH`. There, `azu update` needs no `sudo`. [The systems with a binary](../command-reference/azu-update.md#quickstart-and-command-syntax).
{% endtab %}

{% tab title="From source, system-wide" %}
```bash
git clone https://github.com/azutoolkit/azu_cli.git
cd azu_cli
shards install
sudo make install      # builds a release binary, copies it to /usr/local/bin/azu, installs the man page
```
{% endtab %}

{% tab title="From source, home directory" %}
```bash
git clone https://github.com/azutoolkit/azu_cli.git
cd azu_cli
shards install
make build             # bin/azu
install -m 755 bin/azu ~/.local/bin/azu
```
{% endtab %}
{% endtabs %}

### 3. Check it

```bash
azu version
```

| Make target        | What it does                                         |
| ------------------ | ---------------------------------------------------- |
| `make build`       | `shards build --production`, binary at `bin/azu`     |
| `make install`     | build, then copy to `$(PREFIX)/bin` (default `/usr/local`) and install the man page |
| `make install-man` | the man page only                                    |
| `make clean`       | uninstall                                            |

### 4. Keep it up to date

```bash
azu update             # sudo azu update when it is in /usr/local/bin
```

An `azu` that does not know `update` is older than the command: install it once more with the steps above.

## Shell completion

{% tabs %}
{% tab title="bash" %}
```bash
echo 'eval "$(azu completion bash)"' >> ~/.bashrc
```
{% endtab %}

{% tab title="zsh" %}
```bash
echo 'eval "$(azu completion zsh)"' >> ~/.zshrc
```
{% endtab %}

{% tab title="fish" %}
```bash
azu completion fish > ~/.config/fish/completions/azu.fish
```
{% endtab %}
{% endtabs %}

Open a new shell, then type `azu g<Tab>`.

## Realistic output

{% code title="terminal" %}
```text
$ azu version
Azu CLI v0.1.46
Crystal 1.22.1
Topia CLI Framework

Plugins:
  - Generator Plugin v1.0.0
  - Database Plugin v1.0.0
  - Development Plugin v1.0.0
```
{% endcode %}

On a color terminal inside a project the same command is a card that also lists the `azu`, `cql` and `joobq`
versions from `shard.lock` (`--ui plain` for the text above).

*Plain output, as printed in a pipe, in CI or with `--ui plain`.*


## Do's and don'ts

{% hint style="info" %}
**Pro tip:** `azu completion` with no shell argument guesses from `$SHELL`; `--shell NAME` forces one.
{% endhint %}

{% hint style="success" %}
Run `azu doctor` in a project after installing. It checks Crystal, shards, dependencies, database, ports and secrets, and
changes nothing.
{% endhint %}

{% hint style="warning" %}
`azu --version` is not understood (it reports an unknown command). Use `azu version`.
{% endhint %}

{% hint style="danger" %}
Do not run the CLI inside a checkout you do not trust. It loads the project's `.env*` files and compiles and runs the
project's own code.
{% endhint %}

<details>

<summary>Troubleshooting</summary>

**`crystal: command not found`**: the Crystal bin directory is not on `PATH`; open a new shell or check the installer output.

**`Error: Package ... not found` during `shards install`**: network access to GitHub is required to fetch dependencies.

**Linker errors about `sqlite3`, `ssl` or `yaml`**: install the development packages from the Ubuntu tab above.

**Permission denied on `make install`**: use `sudo`, or the "From source, home directory" tab.

</details>
