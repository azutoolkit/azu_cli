---
description: Generate an Azu::Mailer with one method and a pair of Jinja templates per email.
---

# Mailer

`azu generate mailer` writes a mailer on azu's `azu/mail`: a class with one method per email, an HTML and a
text template for each, a preview, a spec, and the layout and initializer all mailers share.

## Overview & visual demo

<figure><img src="../assets/terminal-ui/12-generate-written.png" alt="azu generate after writing: the written files with line counts"><figcaption><p>After Enter, <code>azu g</code> lists the files it wrote and their line counts.</p></figcaption></figure>

```mermaid
flowchart LR
  A["azu g mailer User welcome"] --> B["src/mailers/user_mailer.cr"]
  A --> C["public/templates/mailers/user/welcome.html.jinja and .text.jinja"]
  A --> P["src/mailers/previews/user_mailer_preview.cr"]
  A --> D["src/initializers/mail.cr (once)"]
  B --> E["UserMailer.new.welcome(to).deliver"]
  E --> F["MAIL_URL: SMTP, or the log in development"]
```

{% hint style="warning" %}
The mailer needs an azu release that has `azu/mail` (1.6 or newer), which is what a new project requires. A
project generated earlier requires `~> 1.0.4`: there the command stops, says so and writes nothing. Set
`version: ">= 1.39.1, < 2.0"` for azu in `shard.yml`, run `shards update azu` and run it again.
{% endhint %}

## Quickstart & command syntax

```bash
azu g mailer User welcome password_reset
```

| Argument or option | Meaning | Default |
|---|---|---|
| `name` | What the mailer mails about: `User` and `UserMailer` both give `UserMailer` | required |
| `emails` | One method each: lower case letters, digits and underscores | `welcome` |
| `--force` | Replace a mailer and templates that exist | off |

Send a message:

```crystal
UserMailer.new.welcome("ada@example.com").deliver
```

| Environment | Without `MAIL_URL` |
|---|---|
| development | the subject and recipients are written to the log |
| test | messages are kept in memory: `Azu::Mail.deliveries` |
| production, staging | the app refuses to start |

Set `MAIL_URL=smtp://user:password@host:587` (or `smtps://`) and `MAIL_FROM="App <noreply@example.com>"` to
deliver. In a project with JoobQ, `src/initializers/mail.cr` has the two lines to uncomment for
`deliver_later`.

## Realistic output

```text
src/mailers/user_mailer.cr
public/templates/mailers/user/welcome.html.jinja
public/templates/mailers/user/welcome.text.jinja
public/templates/mailers/user/password_reset.html.jinja
public/templates/mailers/user/password_reset.text.jinja
src/mailers/previews/user_mailer_preview.cr
spec/mailers/user_mailer_spec.cr
public/templates/mailers/layout.html.jinja     once; later mailers leave it alone
public/templates/mailers/layout.text.jinja     once
src/initializers/mail.cr                       once
.env.example                      MAIL_URL and MAIL_FROM, commented, once
```

{% code title="src/mailers/user_mailer.cr" %}
```crystal
# Emails about user. Each method builds a message from the templates in
# public/templates/mailers/user/ (`<email>.html.jinja` and `<email>.text.jinja`).
#
#   UserMailer.new.welcome("ada@example.com").deliver
#
# The sender is MAIL_FROM unless a `default from:` line names one here.
class UserMailer < Azu::Mailer
  def welcome(to : String) : Azu::Mail::Message
    mail to: to, subject: "Welcome", template: "mailers/user/welcome", data: {email: to}
  end

  def password_reset(to : String) : Azu::Mail::Message
    mail to: to, subject: "Password reset", template: "mailers/user/password_reset", data: {email: to}
  end
end
```
{% endcode %}

The templates extend `mailers/layout.html.jinja` and `mailers/layout.text.jinja`: change those for a header, footer or
style every mail has. The preview shows each mail with example data in the Mail tab of `/dev-dashboard` and with
[`azu mail:preview`](../command-reference/azu-mail.md). It is left out when the project's azu has no previews yet.

Add parameters to a method and pass them in `data:`; the templates read them by name. The HTML template is
escaped like a page.

## Do's and don'ts

{% hint style="success" %}
Do write both templates. A message with an HTML and a text body is read by every mail client.
{% endhint %}

{% hint style="danger" %}
Don't put SMTP credentials in a file you commit. `MAIL_URL` belongs in the environment or the git-ignored
`.env`.
{% endhint %}

## See also

- [Mail reference](https://github.com/azutoolkit/azu/blob/master/docs/reference/api/mail.md)
- [JoobQ](joobq.md)
