---
description: Approve, with your SSH key, that somebody looks at the dev dashboard of a production app, or changes something from it.
---

# azu approve

## Overview

An app with approvers lets nobody look alone. Somebody ran [`azu connect`](azu-connect.md) and sent you a message with a text that starts with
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

Once, on your machine:

```sh
azu approve --setup
```

It finds your Ed25519 SSH key, or offers to make one, asks for your name and prints one line. Send that line to whoever maintains the app.
From then on, copy the whole message somebody sent you and run:

```sh
azu approve
```

It takes the request from your clipboard, or asks you to paste it, and shows what it says. Answer `y`, or a smaller number of minutes. Your
answer is on your clipboard: paste it into the same chat.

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

Let ana look at https://ledger-production.example.com for 30 minutes, as sam? [y/N, or fewer minutes]:
```

Whoever you approved then sees this, and can change nothing in it:

<figure><img src="../assets/terminal-ui/remote-dashboard.png" alt="The read-only dev dashboard of a production app"><figcaption><p>What an approval opens.</p></figcaption></figure>

Send the message with the `azu-approval:` text back. It is no secret: it opens nothing without the asker's SSH key.

## Sign a change

Somebody in [edit mode](azu-connect.md#change-something---edit) needs your signature for each change. They send you a message with
`azu-change:` in it. Copy it, run `azu approve`, and read all of it: the app makes exactly what you see.

```text
  Who       ana
  Their key SHA256:ZxTZQ/K7JZpz0mHqWqdmYCUcq3MAtnu9TYA66TCBkxM

PRODUCTION  Ledger, https://ledger-production.example.com, instance web-1
Run the task users:unlock

  Task          users:unlock
  What it does  Lets somebody sign in again
  email         ada@example.com

  In their words:
  > reason: Ada is locked out
  > ticket: -

  Check with them that they sent it, over a way you trust.

Run the task users:unlock on https://ledger-production.example.com: sign this? It is made as soon as they have your answer; there are 14 minutes left [y/N]:
```

Your answer, `azu-signed:`, is for this one change, once. An approval for edit mode says `see the dashboard and ask for changes` at **May**; it
lets nothing be changed by itself.

## Do's and don'ts

* Read the address of the deployment: it is what you sign for. Lines that start with `>` are the asker's own words, checked by nobody. The app keeps your name, your key and the reason with the session.
* Approve the shortest time that is enough (a number in place of `y`).
* Use a hardware key (`ssh-keygen -t ed25519-sk`): then nothing on your machine can approve without your touch.

{% hint style="warning" %}
A request is not signed. Ask the person whether they sent it before you sign: in the chat it came from, somebody else may have written it.
{% endhint %}

## Options

| Option | What it does |
| --- | --- |
| `--setup` | Prints your line for the app's configuration, and remembers your name and key |
| `--as NAME` | Your name in the app's list of approvers. Asked for once, then remembered |
| `--key PATH` | Your Ed25519 SSH key, then remembered. Default: `~/.ssh/id_ed25519_sk`, then `~/.ssh/id_ed25519` |
| `--minutes N` | Approves a shorter time than was asked for, never a longer one |
| `--request FILE` | Reads the request, or with `--revoke` the approval, from a file |
| `--revoke [APP]` | Takes an approval back. `APP`, `--ssh`, `--url` and `--remote-port` are those of `azu connect` |

{% hint style="info" %}
It needs a terminal and has no `--yes`, so that neither a script nor an agent approves in your name. Without a hardware key, though, a
program that can use your `ssh-agent` could sign without this command: the app can insist on a touch (`require_touch`).
{% endhint %}

## Take an approval back

```sh
azu approve --revoke azu-production
```

Choose it from the approvals you gave on this machine, or paste another. The app ends its session at once. This reaches the one instance `APP` leads to, and is forgotten when that
instance restarts, unless the app keeps it (`revoked` in
[azu's reference](https://azutoolkit.org/docs/azu/reference/dev/remote-dashboard)).

## Exit codes

`0` signed or taken back, `1` not approved or refused, `2` invalid usage or no terminal.
