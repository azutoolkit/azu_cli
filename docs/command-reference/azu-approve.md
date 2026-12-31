---
description: Approve, with your SSH key, that somebody looks at the dev dashboard of a production app.
---

# azu approve

## Overview

Somebody ran [`azu connect --dashboard`](azu-connect.md) and sent you a text that starts with
`azu-request:`. You decide whether they may look. The app has a list of its approvers and their SSH keys, and checks your signature itself.

```mermaid
sequenceDiagram
  participant Ana as Ana, azu connect
  participant Sam as Sam, azu approve
  participant App as The app
  Ana->>Sam: azu-request (who, why, how long)
  Sam->>Ana: azu-approval, signed with Sam's SSH key
  Ana->>App: the approval, and a session key signed with Ana's SSH key
  App->>Ana: the dashboard, until the time is over
```

## Quickstart

```sh
azu approve
```

It asks for the text, shows what it says, and signs after a `y`.

## Realistic output

```text
  Deployment  https://ledger-production.example.com
  Who         ana
  Their key   SHA256:ZxTZQ/K7JZpz0mHqWqdmYCUcq3MAtnu9TYA66TCBkxM
  May         see the dashboard; change nothing
  Minutes     30
  Asked at    2026-11-02 14:05

  In their words:
  > app: Ledger
  > reason: Checkout answers 500
  > ticket: OPS-7

  Anybody can write a request. Check with them that they sent it, over a way you trust.

Let ana look at https://ledger-production.example.com for 30 minutes, as sam? [y/N]:
```

Whoever you approved then sees this, and can change nothing in it:

<figure><img src="../assets/terminal-ui/remote-dashboard.png" alt="The read-only dev dashboard of a production app"><figcaption><p>What an approval opens.</p></figcaption></figure>

Send the `azu-approval:` text back. It is no secret: it opens nothing without the asker's SSH key.

## Do's and don'ts

* Read the address of the deployment: it is what you sign for. Lines that start with `>` are the asker's own words, checked by nobody. The app keeps your name, your key and the reason with the session.
* Approve the shortest time that is enough (`--minutes`).
* Use a hardware key (`ssh-keygen -t ed25519-sk`): then nothing on your machine can approve without your touch.

{% hint style="warning" %}
A request is not signed. Ask the person whether they sent it before you sign: in the chat it came from, somebody else may have written it.
{% endhint %}

## Options

| Option | What it does |
| --- | --- |
| `--as NAME` | Your name in the app's list of approvers. Default: your user name |
| `--key PATH` | Your Ed25519 SSH key. Default: `~/.ssh/id_ed25519_sk`, then `~/.ssh/id_ed25519` |
| `--minutes N` | Approves a shorter time than was asked for, never a longer one |
| `--request FILE` | Reads the request, or with `--revoke` the approval, from a file |
| `--revoke` | Takes an approval back. Needs `--ssh HOST` or `--url URL`, as `azu connect` does |

{% hint style="info" %}
It needs a terminal and has no `--yes`, so that neither a script nor an agent approves in your name. Without a hardware key, though, a
program that can use your `ssh-agent` could sign without this command: the app can insist on a touch (`require_touch`).
{% endhint %}

## Take an approval back

```sh
azu approve --revoke --ssh azu-production
```

Paste the approval. The app ends its session at once. This reaches the one instance `--ssh` or `--url` leads to, and is forgotten when that
instance restarts, unless the app keeps it (`revoked` in
[azu's reference](https://azutoolkit.org/docs/azu/reference/dev/remote-dashboard/)).

## Exit codes

`0` signed or taken back, `1` not approved or refused, `2` invalid usage or no terminal.
