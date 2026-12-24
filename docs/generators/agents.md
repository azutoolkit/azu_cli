---
description: Generate a page where a signed-in person creates and revokes their own AI agents, each with a token of its own.
---

# Agents

`azu generate agents` gives the people of your app AI agents of their own. Each agent has a token, works for the person who
added it, and stops working when that person revokes it.

## Overview & visual demo

<figure><img src="../assets/agentic/agents.png" alt="The agents page: a new token shown once with the command for Claude Code, a form to add an agent, and the list with Revoke buttons"><figcaption><p><code>/account/agents</code> right after creating an agent. This is the only time its token is shown.</p></figcaption></figure>

```mermaid
flowchart LR
  P["Signed-in person"] -- "creates, revokes" --> T["agents table<br/>(digest of the token)"]
  A["AI agent"] -- "Bearer token" --> G["AgentGate"]
  G -- "asks" --> T
  G -- "unknown or revoked" --> X["401"]
  G -- "agent, for its person" --> E["your tools"]
```

{% hint style="warning" %}
It is for web projects where people sign in: run [`azu generate auth`](auth.md) first. In an API project, or without
sign-in, the command writes nothing and says why.
{% endhint %}

## Quickstart & command syntax

```bash
azu g auth          # if people cannot sign in yet
azu g agents
azu db:migrate
```

It takes no name. Sign in, open `/account/agents` and add an agent. The page shows its token once, with the command that
connects Claude Code. Any other MCP client connects to `https://<your host>/mcp` with the header
`Authorization: Bearer <token>`.

## Realistic output

```text
src/models/agent.cr                    the agent, with the digest of its token
src/db/migrations/<version>_create_agents.cr
src/db/schema.cr                       the table
src/requests/agents/                   index, create, revoke
src/pages/agents/index_page.cr
src/endpoints/agents/                  /account/agents: index, create, revoke
public/templates/<project>/agents/index_page.jinja
src/initializers/agents.cr             who gets in, and the MCP server
src/<project>.cr                       the gate and the MCP server in `handlers`, once
public/templates/helpers/_sections.jinja   the link in the navigation
spec/agents/agent_access_spec.cr
spec/support/spec_agent.cr             the agent the specs use
```

{% code title="src/initializers/agents.cr" %}
```crystal
# AI agents: who gets in, and the MCP server that offers them the endpoints with `mcp_tool`. A signed-in person creates
# an agent at /account/agents and gives its token to the client, which connects to /mcp with the header
# `Authorization: Bearer <token>`. Without a known token nothing answers.
require "azu/mcp"

module AgentAccess
  # The MCP server answers at /mcp and /mcp/. Every route of an agent's tool is below /agent/, so the gate covers it too.
  PATHS = ["/mcp", "/mcp/", "/agent/"]
  # What every token starts with, so that a leaked one is easy to recognise.
  PREFIX = "agt_"

  # The agent with this token digest, or nil. src/models/agent.cr puts the agents table here, and the specs an agent of
  # their own (spec/support/spec_agent.cr), so they need no database. Until then nobody gets in.
  class_property lookup : Proc(String, Azu::Auth::Agent?) = ->(_digest : String) { nil.as(Azu::Auth::Agent?) }

  # The agent a token belongs to, or nil.
  def self.find(token : String) : Azu::Auth::Agent?
    lookup.call(Azu::Auth::AgentToken.digest(token))
  end

  # The person the calling agent works for. Use it in a tool to read and write what belongs to that person, and
  # nothing else: 403 for anyone who acts for nobody.
  def self.person(principal : Azu::Auth::Principal) : Azu::Auth::Principal
    principal.as?(Azu::Auth::Agent).try(&.delegator) ||
      raise Azu::Response::Error.new("An agent acting for a person is needed here", HTTP::Status::FORBIDDEN, [] of String)
  end

  def self.gate : Azu::Handler::AgentGate
    Azu::Handler::AgentGate.new(paths: PATHS, prefix: PREFIX) { |token, _context| find(token) }
  end

  def self.mcp : Azu::MCP::Handler
    Azu::MCP::Handler.new(Azu::App.default, info: Azu::MCP::Info.new("blog", "1.0.0"))
  end
end
```
{% endcode %}

### In a tool

`AgentAccess.person` is the person the calling agent works for. Read and write only what belongs to that person:

```crystal
person = AgentAccess.person(principal!) # 403 for anyone who acts for nobody
note = Note.new(user_id: person.id.to_i64, title: create_note_request.title)
```

### In a spec

`SpecAgent::TOKEN` is the token of an agent that exists only in the specs, so they need no database:

```crystal
client = Azu::Testing::Client.new(handlers: chain).as_agent(SpecAgent::TOKEN)
```

### Moving from AGENT_TOKEN

The first [`azu generate mcp_tool`](mcp-tool.md) lets one agent in, by the `AGENT_TOKEN` of the environment. `azu generate
agents` replaces that:

- `src/initializers/agents.cr` is replaced when it is as `mcp_tool` wrote it. **The old token then opens nothing**: create an
  agent on the page, give its token to the client, and remove `AGENT_TOKEN` from `.env`, `.env.example` and your deployment.
- If you edited that file, it stays as it is and keeps deciding who gets in. What the table needs is written beside it, to
  `src/initializers/agents_table.cr`, and the command says which line to change.
- The specs of your tools are switched to `SpecAgent::TOKEN`.

## Do's and don'ts

{% hint style="success" %}
Do leave decisions to people: let a [run](run.md) wait at an `approval` step, and decide it in an endpoint a signed-in
person calls.
{% endhint %}

{% hint style="danger" %}
Don't log a token or store it. The app keeps its SHA-256 digest and last four characters; a lost token is replaced by a new agent.
{% endhint %}

A person can have 20 agents at a time (`MOST` in `create_endpoint.cr`). Tokens do not expire.

## See also

- [An app AI agents use](../getting-started/agentic-app.md): a new project with all of this and a worked example
- [MCP tool](mcp-tool.md)
- [Policy](policy.md)
