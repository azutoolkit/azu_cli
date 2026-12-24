---
description: Create an app that AI agents use for the people who sign in, and take a refund from an agent's request to a person's approval.
---

# An app AI agents use

`azu new --type agentic` creates a web app with sign-in, a page where people add their AI agents, an MCP server the agents
connect to, and durable runs. It comes with one working example: an agent asks for a refund, a person approves it.

## Overview & visual demo

<figure><img src="../assets/agentic/refunds.png" alt="The refunds page: one refund waits with a model's assessment and the buttons Approve and Decline, another is issued"><figcaption><p>What the agent's person sees at <code>/refunds</code>.</p></figcaption></figure>

```mermaid
sequenceDiagram
  participant Agent
  participant App
  participant Worker
  participant Person
  Agent->>App: request_refund (over MCP)
  App->>Worker: starts the run
  Worker->>Worker: a model assesses the reason
  Person->>App: approves at /refunds
  App->>Worker: the run goes on
  Worker->>App: the refund is issued, once
  Agent->>App: refund_status
```

No money moves. A comment in the run shows where your payment call goes.

## Quickstart & command syntax

### Create it and run it

You need Crystal and a running Redis.

```bash
azu new support --type agentic
cd support
azu db:setup
azu serve
```

In a second terminal, start the worker. It runs the steps of the runs; without it a refund stays "Being assessed".

```bash
azu jobs:worker
```

### Add an agent

1. Open <http://localhost:4000/register>, sign up and sign in.
2. Open **Agents**, give the agent a name and press **Create agent**.
3. Copy the token. It is shown only this once.

The page also shows the command for Claude Code. Any MCP client works: the address is `http://localhost:4000/mcp`, with the
header `Authorization: Bearer <token>`.

### Ask for a refund

Tell your agent, for example: *"Ask for a refund of 12.50 for order A-1001. The mug arrived broken."* It calls the tool
`request_refund`. Open **Refunds**: the request waits for you. Approve it, and the run marks it as issued. The agent sees
that with `refund_status`.

The agent cannot approve it. No tool does that, the page needs your session, and `RefundPolicy` and the run both refuse
an agent. Another person does not see it, and neither do their agents.

### The model's assessment

Without a key the example works and shows no assessment. To get one, set the key of your provider in `.env` and restart the
worker:

```text
AI_API_KEY=...
```

`src/initializers/ai.cr` names the provider and the model. The order number, the amount and the reason are sent to it. What
it answers is shown as written by a model and decides nothing.

{% hint style="warning" %}
In production the app does not boot without `AI_API_KEY` while the example is there. The project's README says how to
take the model out.
{% endhint %}

## Realistic output

The tool `request_refund` answers the agent with:

```json
{"order_number":"A-1001","amount_cents":1250,"status":"requested"}
```

The status goes from `requested` to `approved` to `issued`, or ends as `declined`, or as `closed` when nobody answers within
two days.

Where things are:

| File | What it does |
|---|---|
| `src/initializers/agents.cr` | Who gets in, and the MCP server |
| `src/endpoints/agent_tools/` | The tools: `request_refund`, `refund_status` |
| `src/runs/refund_run.cr` | The steps: assess, a person's approval, issue |
| `src/ai/refund_assessment.cr` | The question to the model, and the rules its answer must keep |
| `src/policies/refund_policy.cr` | Who may see and decide a refund |
| `src/endpoints/refunds/` | The page and the decision |

The specs beside them need no database, no Redis and no key.

### Make it yours

```bash
azu generate mcp_tool FindOrder order_number:string --read-only
azu generate run Onboarding prepare confirm:approval send
azu generate policy Order cancel --owner user_id
```

Start without the refunds with `--no-example`. In a web app you already have, [`azu generate agents`](../generators/agents.md)
adds the agents page.

## Do's and don'ts

{% hint style="success" %}
Do let a tool work only with the records of `AgentAccess.person(principal!)`, the person the agent works for.
{% endhint %}

{% hint style="danger" %}
Don't offer a decision as a tool, and don't let code decide by what a model or an agent wrote.
{% endhint %}

## See also

- [Agents](../generators/agents.md), [MCP tool](../generators/mcp-tool.md), [Durable run](../generators/run.md), [Model question](../generators/ai.md), [Policy](../generators/policy.md)
- [azu runs:*](../command-reference/azu-runs.md): look at a run, and cancel it, from the terminal
