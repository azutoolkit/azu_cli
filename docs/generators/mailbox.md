---
description: Generate an Azu::Mailbox that processes the mail to an address, with its route and a spec.
---

# Mailbox

`azu generate mailbox` writes what the app does with the mail to one or more addresses, and the route that brings it there.

## Overview & visual demo

<figure><img src="../assets/terminal-ui/12-generate-written.png" alt="azu generate after writing: the written files with line counts"><figcaption><p>After Enter, <code>azu g</code> lists the files it wrote and their line counts.</p></figcaption></figure>

```mermaid
flowchart LR
  A["azu g mailbox Support support@example.com"] --> B["src/mailboxes/support_mailbox.cr"]
  A --> C["a line in src/mailboxes/routes.cr"]
  A --> D["spec/mailboxes/support_mailbox_spec.cr"]
```

{% hint style="warning" %}
Run [`azu mailbox:install`](../command-reference/azu-mailbox.md) first. Without it the command stops, says so and writes
nothing.
{% endhint %}

## Quickstart & command syntax

```bash
azu g mailbox Support support@example.com help@example.com
```

| Argument or option | Meaning | Default |
|---|---|---|
| `name` | `Support` or `SupportMailbox` | required |
| `addresses` | The addresses whose mail it takes | one made of the name, such as `support@example.com`, to replace |
| `--force` | Replace a mailbox that exists | off |

The first route that fits wins. A new route goes above `route :all`, and an address that another mailbox takes already is
refused. For patterns write the route yourself:

```crystal
Azu::Mailbox.routing do
  route /^reply\+\w+@/, to: Blog::ReplyMailbox
  route :all, to: Blog::OtherMailbox
end
```

## Realistic output

```text
src/mailboxes/support_mailbox.cr
spec/mailboxes/support_mailbox_spec.cr
src/mailboxes/routes.cr          one line per address
spec/support/inbound_mail.cr     once
```

{% code title="src/mailboxes/support_mailbox.cr" %}
```crystal
module Blog
  # What the app does with mail to support@example.com, help@example.com (src/mailboxes/routes.cr).
  class SupportMailbox < Azu::Mailbox::Base
    # Methods to call first. `bounced!` in one turns the mail down, `bounce_with(message)` also answers it.
    # before_processing :known_sender

    # `mail` has `from`, `subject`, `text`, `html` and `attachments`. Anyone can write any sender: do not take `from` as
    # proof of who wrote. When this raises, the mail is processed again, so put what may happen once in a transaction
    # at the end.
    def process : Nil
      Log.info { "Support mail #{inbound_email.id} came: say what to do with it in src/mailboxes/support_mailbox.cr" }
    end
  end
end
```
{% endcode %}

{% code title="spec/mailboxes/support_mailbox_spec.cr" %}
```crystal
require "../spec_helper"
require "../support/inbound_mail"

describe Blog::SupportMailbox do
  it "takes the mail to support@example.com" do
    mailbox_for(inbound_mail(to: "support@example.com")).should eq "Blog::SupportMailbox"
  end

  it "processes a mail" do
    mailbox = Blog::SupportMailbox.new(inbound_mail(to: "support@example.com", subject: "Hello", text: "Hi"))
    mailbox.process
    mailbox.mail.subject.should eq "Hello"
    mailbox.bounced?.should be_false
  end
end
```
{% endcode %}

To try it with a mail of your own: `azu mailbox:deliver mail.eml --to support@example.com`.

The spec needs neither a database nor a worker: `inbound_mail` makes a mail, `mailbox_for` says where the routes send it.

## Do's and don'ts

{% hint style="success" %}
Do put what may happen once, such as creating a ticket, in a transaction at the end of `process`. When it raises, the mail
is processed again.
{% endhint %}

{% hint style="danger" %}
Don't take `mail.from` as proof of who wrote: anyone can write any sender.
{% endhint %}

## See also

- [azu mailbox:*](../command-reference/azu-mailbox.md)
- [Mailer](mailer.md), for mail the app sends
