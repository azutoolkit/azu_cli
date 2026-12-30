---
description: List the application's mail previews (azu/mail), or build one in the terminal or to a file.
---

# azu mail:preview

## Overview

`azu mail:preview` builds a mail from example data and shows it. It compiles and loads `src/<project>.cr` (the server is
not started) and never sends anything. A preview is a method of an `Azu::Mail::Preview` class; `azu generate mailer`
writes one per email to `src/mailers/previews/`.

<figure><img src="../assets/terminal-ui/19-dev-commands.png" alt="The Commands panel of azu dev, listing the commands it can run"><figcaption><p>The Commands panel of <code>azu dev</code>, which lists <code>mail:preview</code> under App in a project whose azu has mail previews (the screenshot was taken before it was added).</p></figcaption></figure>

```mermaid
flowchart LR
  CLI[azu mail:preview] --> Script[Compile a script against the app]
  Script --> Preview["UserMailerPreview#welcome"]
  Preview --> Mail[Headers, text and HTML]
```

{% hint style="info" %}
The command needs an azu that has mail previews. With an older one it says so and ends with exit code 1.
{% endhint %}

## Quickstart

```sh
azu mail:preview
azu mail:preview 'UserMailer#welcome'
azu mail:preview 'UserMailer#welcome' --part html --output welcome.html
```

| Argument or option | Meaning | Default |
|---|---|---|
| `preview` | Which preview to build | list them all |
| `--part text\|html` | The body to show | `text`, or `html` for a mail without a text body |
| `--output FILE` | Write the body to a file, replacing it | print it |
| `--json` | One document with the headers, both bodies and the attachments' names | off |

## Realistic output

```text
Subject: Welcome
From: App <noreply@example.com>
To: ada@example.com

Welcome

This message was sent to ada@example.com.
```

A line `Cannot be sent:` says what is missing, for example a sender when `MAIL_FROM` is not set.

## Do's and don'ts

{% hint style="success" %}
Do open the Mail tab of `/dev-dashboard` to see a mail as a mail program shows it, with its inline images.
{% endhint %}

{% hint style="danger" %}
Don't deliver mail or write to the database in a preview: listing it does not run it, but opening it does.
{% endhint %}

## See also

- [Mailer generator](../generators/mailer.md)
- [azu doctor](azu-doctor.md), which checks `MAIL_URL` and `PUBLIC_URL`
