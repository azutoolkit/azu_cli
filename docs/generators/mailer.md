---
description: Generate an Azu::Mailer with one method and a pair of Jinja templates per email.
---

# Mailer

`azu generate mailer` writes a mailer on azu's `azu/mail`: a class with one method per email, an HTML and a
text template for each, and the initializer that loads mail. It needs an azu release that has `azu/mail`;
with an older one installed the command stops and says so.

```bash
azu g mailer User welcome password_reset
```

| Argument | Meaning |
|---|---|
| name | what the mailer mails about: `User` and `UserMailer` both give `UserMailer` |
| emails | one method each (default `welcome`): lower case letters, digits and underscores |
| `--force` | replace a mailer and templates that exist |

## What it writes

```text
src/mailers/user_mailer.cr
public/templates/mailers/user/welcome.html.jinja
public/templates/mailers/user/welcome.text.jinja
public/templates/mailers/user/password_reset.html.jinja
public/templates/mailers/user/password_reset.text.jinja
src/initializers/mail.cr          once; later mailers leave it alone
.env.example                      MAIL_URL and MAIL_FROM, commented, once
```

```crystal
class UserMailer < Azu::Mailer
  def welcome(to : String) : Azu::Mail::Message
    mail to: to, subject: "Welcome", template: "mailers/user/welcome", data: {email: to}
  end
end
```

Add parameters to a method and pass them in `data:`; the templates read them by name. The HTML template is
escaped like a page.

## Send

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

## See also

- [Mail reference](https://github.com/azutoolkit/azu/blob/master/docs/reference/api/mail.md)
- [JoobQ](joobq.md)
