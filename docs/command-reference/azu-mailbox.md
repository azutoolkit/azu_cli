---
description: Take mail in an application (azu/mailbox), with its tables, the addresses mail providers send to, and the routes to your mailboxes.
---

# azu mailbox:install

## Overview

`azu mailbox:install` lets a web or api project receive mail. Each mail is kept in the database once, then goes to the
mailbox its address names: a class of yours, which [`azu generate mailbox`](../generators/mailbox.md) writes.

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
It needs azu 1.39.0 or later. With an older one the command says so and ends with exit code 1.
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

With the server and `azu jobs:worker` running:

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
