---
description: Generate a question to a language model whose answer is checked before your code sees it.
---

# Model question

`azu generate ai` writes a class that asks a language model one thing, on azu's `azu/ai`. The fields you name are the
answer: a typed struct with rules, checked before your code sees it.

## Overview & visual demo

<figure><img src="../assets/terminal-ui/12-generate-written.png" alt="azu generate after writing: the written files with line counts"><figcaption><p>After Enter, <code>azu g</code> lists the files it wrote and their line counts.</p></figcaption></figure>

```mermaid
flowchart LR
  A["azu g ai TicketTriage severity:int32 summary:string"] --> B["src/ai/ticket_triage.cr"]
  A --> C["spec/ai/ticket_triage_spec.cr (no key, no cost)"]
  A --> D["src/initializers/ai.cr (once)"]
  B --> E["TicketTriage.new.call(text)"]
  E --> F["Answer: severity, summary"]
```

{% hint style="warning" %}
It needs azu 1.25 or newer, which a new project requires. In an older project the command stops, says so and writes
nothing: set `version: ">= 1.25.0, < 2.0"` for azu in `shard.yml`, run `shards update azu` and run it again.
{% endhint %}

## Quickstart & command syntax

```bash
azu g ai TicketTriage severity:int32 summary:string
```

| Argument or option | Meaning | Default |
|---|---|---|
| `name` | What the question is for. A name the app already uses is refused | required |
| `fields` | The answer, as `name:type`: `string`, `text`, `int32`, `int64`, `float32`, `float64`, `bool` | the answer is text |
| `--force` | Replace a question that exists | off |

| Variable | Meaning |
|---|---|
| `AI_API_KEY` | The provider's key. Put it in the git-ignored `.env` |
| `AI_PROVIDER` | `anthropic` (the default), `openai`, `gemini`, `grok` or `custom` |
| `AI_MODEL` | The model. Required for every provider but `anthropic` |

{% hint style="warning" %}
From the first model question on, the app does not boot in production without `AI_API_KEY`.
{% endhint %}

Each call costs money and can take many seconds: prefer a [job](joobq.md) or a [run](run.md) to a request someone
waits for.

## Realistic output

```text
src/ai/ticket_triage.cr
spec/ai/ticket_triage_spec.cr
src/initializers/ai.cr    once
src/<project>.cr          one require, once
.env.example              AI_PROVIDER, AI_API_KEY and AI_MODEL, without a key, once
```

{% code title="src/ai/ticket_triage.cr" %}
```crystal
module Blog
  # Asks a model: `TicketTriage.new.call(text)`. The call can take many seconds and can fail with an
  # `Azu::AI::Error`, so prefer a job or a run to a request someone waits for.
  #
  # The text goes to the provider: leave out what must not leave your systems. What comes back is untrusted
  # input: its shape and rules were checked, not whether it is true.
  struct TicketTriage
    # What the model is told to do, apart from the text.
    SYSTEM = "You do the ticket triage. Use only what the text says."

    # The answer. The model reads each `Azu::Doc`; an answer that breaks a rule is sent back to it once.
    struct Answer
      include Azu::Request

      @[Azu::Doc("Severity")]
      getter severity : Int32

      @[Azu::Doc("Summary")]
      getter summary : String

      validate summary, presence: true, size: 1..2000
      # A number needs its limits: validate severity, gte: 1, lte: 4
    end

    def call(text : String) : Answer
      Azu::AI.ask(Answer, text, system: SYSTEM)
    end
  end
end
```
{% endcode %}

The spec answers in place of the model with `Azu::AI.fake`:

{% code title="spec/ai/ticket_triage_spec.cr" %}
```crystal
require "../spec_helper"
require "azu/ai/testing"

# Nothing is asked here: the fake answers in place of the model, without a key.
describe Blog::TicketTriage do
  after_each { Azu::AI.unfake }

  it "reads the model's answer" do
    model = Azu::AI.fake { |_request| {severity: 1, summary: "summary"}.to_json }

    answer = Blog::TicketTriage.new.call("Some text")
    answer.severity.should eq 1
    answer.summary.should eq "summary"
    model.requests.first.prompt.should contain "Some text"
  end

  it "refuses an answer that breaks a rule" do
    Azu::AI.fake { |_request| {severity: 1, summary: ""}.to_json }

    expect_raises(Azu::Structured::Invalid) { Blog::TicketTriage.new.call("Some text") }
  end
end
```
{% endcode %}

## Do's and don'ts

{% hint style="success" %}
Do write the rules and the `Azu::Doc` texts: the model reads both, and an answer that breaks a rule is sent back once.
{% endhint %}

{% hint style="danger" %}
Don't treat the answer as true or as an instruction. Its shape was checked, not its content.
{% endhint %}

## See also

- [Durable run](run.md)
- [Model client reference](https://github.com/azutoolkit/azu/blob/master/docs/reference/api/ai.md)
