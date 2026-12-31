---
description: Take mail in an application (azu/mailbox), see what came and which mailbox took it, try a mail from a file, and delete old ones.
---

# azu mailbox:*

## Overview

`azu mailbox:install` lets a web or api project receive mail. Each mail is kept in the database once, then goes to the
mailbox its address names: a class of yours, which [`azu generate mailbox`](../generators/mailbox.md) writes. The other commands compile and load `src/<project>.cr` (the server is not started) and use the database the app
uses. None of them prints an address or what a mail says.

| Command | Does |
|---|---|
| `azu mailbox:install` | Adds the tables, the initializer, the routes file and the settings |
| `azu mailbox:routes` | Lists which mailbox takes which mail, in order |
| `azu mailbox:list` | Counts the mails by status and lists the 50 newest |
| `azu mailbox:deliver FILE.eml` | Gives the app a mail from a file and has its mailbox process it now |
| `azu mailbox:incinerate` | Deletes finished mails that are old |

```mermaid
flowchart LR
  Provider[Postmark, SendGrid, Mailgun, SES or your mail server] --> Inbound["/inbound/..."]
  Inbound --> Tables[azu_inbound_emails]
  Tables --> Worker[azu jobs:worker]
  Worker --> Routes[src/mailboxes/routes.cr]
  Routes --> Mailbox[SupportMailbox]
```

<figure><img src="../assets/dev-dashboard/mailbox.png" alt="The Mailbox tab of the dev dashboard, with the kept mails by status, the routes and the newest mails"><figcaption><p>The Mailbox tab of <code>/dev-dashboard</code>, after a few mails came.</p></figcaption></figure>

{% hint style="info" %}
They need azu 1.39.1 or later. With an older one they say so and end with exit code 1.
{% endhint %}

## Quickstart

```sh
azu mailbox:install
azu generate mailbox Support support@example.com
azu db:migrate
```

The command writes the migration of the two `azu_inbound_*` tables and these files:

| File | Holds |
|---|---|
| `src/initializers/mailbox.cr` | The schema with the tables, the addresses below `/inbound`, and the queue in a project with JoobQ |
| `src/mailboxes/routes.cr` | Which mailbox takes which mail. `--force` does not replace it |
| `src/worker.cr` | With JoobQ: looks for lost mails every 5 minutes, deletes finished ones 30 days after they came |

An address below `/inbound` answers 404 until its setting is there. They are in `.env.example`; the command puts a random
`MAILBOX_RELAY_PASSWORD` into the git-ignored `.env` and does not print it.

| Setting | Turns on |
|---|---|
| `MAILBOX_RELAY_PASSWORD` | `/inbound/relay`, for a mail server of your own |
| `MAILBOX_POSTMARK_PASSWORD` | `/inbound/postmark` |
| `MAILBOX_SENDGRID_PASSWORD` | `/inbound/sendgrid` |
| `MAILBOX_MAILGUN_SIGNING_KEY` | `/inbound/mailgun/mime` |
| `MAILBOX_SES_TOPIC`, `MAILBOX_SES_BUCKET` | `/inbound/ses` |

Production does not boot without one of them, or with a password under 20 characters. It also needs `MAIL_URL`, such as
`smtp://user:password@host:587`, because a mailbox may answer a mail. What to set up at each provider is in
`lib/azu/docs/how-to/mail/receive-mail.md`.

| Option | Meaning | Default |
|---|---|---|
| `--force` | Replace the initializer when it exists | off |

### Try it

A file is enough, without a server or a worker:

```sh
printf 'From: ada@example.org\r\nTo: support@example.com\r\nSubject: Hello\r\n\r\nHi\r\n' > mail.eml
azu mailbox:deliver mail.eml
```

`--to ADDRESS` names the address it was sent to; without it the headers of the mail count. The same mail is processed once:
change the file to try another. A mail that failed is tried again.

This runs the code of your mailbox on the app's database, and a mailbox may answer the mail. When `MAIL_URL` really sends,
or in production, the command asks first; without a terminal it needs `--yes`.

To try the whole way, with the server and `azu jobs:worker` running:

```sh
printf 'From: ada@example.org\r\nSubject: Hello\r\n\r\nHi\r\n' |
  curl -i -u "azu:$MAILBOX_RELAY_PASSWORD" -H 'Content-Type: message/rfc822' \
    -H 'X-Original-To: support@example.com' --data-binary @- http://localhost:4000/inbound/relay
```

It answers 204. The Mailbox tab of `/dev-dashboard` shows the mail and the mailbox that took it.

## Realistic output

```text
$ azu mailbox:install
wrote  src/initializers/mailbox.cr
wrote  src/db/migrations/20261231150355_create_azu_mailbox.cr
wrote  src/mailboxes/routes.cr
wrote  src/blog.cr
wrote  .env.example
wrote  .env
wrote  src/worker.cr
to do  In production set MAIL_URL too (smtp://user:password@host:587): the app does not start without, since a mailbox may answer a mail
Next: azu db:migrate, then azu generate mailbox Support support@example.com
```

```text
$ azu mailbox:deliver mail.eml
Mail 2: delivered, by Blog::SupportMailbox

$ azu mailbox:routes
1  an address  Blog::SupportMailbox
2  every mail  Blog::OtherMailbox

$ azu mailbox:list
2 delivered, 1 failed
3  2026-12-31 16:48:23  file      failed     68B       -
2  2026-12-31 16:45:48  file      delivered  66B       Blog::SupportMailbox
1  2026-12-31 15:31:54  relay     delivered  70B       Blog::SupportMailbox

$ azu mailbox:incinerate --dry-run
Would delete 0 mails
```

`azu mailbox:incinerate` deletes mails that are delivered, bounced or failed and older than `config.mailbox.keep_for`, 30
days unless the app changes it. `--older-than DAYS` takes another age. It asks first, or needs `--yes`.

Every command but `install` answers one JSON document with `--json`.

## Do's and don'ts

{% hint style="success" %}
Do run a worker. Without [JoobQ](../generators/joobq.md) mails are kept but nothing processes them. After you add it, run
`azu mailbox:install --force`.
{% endhint %}

{% hint style="danger" %}
Don't move the schedule from `src/worker.cr` to an initializer: JoobQ starts it in every process that loads it, the web
server and `azu db:migrate` included.
{% endhint %}

{% hint style="warning" %}
MySQL cuts a raw message at 64 KB. Run [`azu storage:install`](azu-storage.md) and uncomment
`require "azu/mailbox/storage"` in the initializer. MySQL is not tested.
{% endhint %}

## See also

- [Mailbox](../generators/mailbox.md), the class that processes the mail
- [azu jobs:*](azu-jobs.md), for the worker
