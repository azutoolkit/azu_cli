---
description: Generate an endpoint that AI agents call as an MCP tool, behind a token.
---

# MCP tool

`azu generate mcp_tool` writes an endpoint an AI agent (Claude, or any other MCP client) can call as a tool. The first one
also sets up the MCP server at `/mcp` and the token that guards it.

## Overview & visual demo

<figure><img src="../assets/terminal-ui/12-generate-written.png" alt="azu generate after writing: the written files with line counts"><figcaption><p>After Enter, <code>azu g</code> lists the files it wrote and their line counts.</p></figcaption></figure>

```mermaid
flowchart LR
  A["AI agent"] -- "Bearer token" --> G["AgentGate"]
  G -- "no or wrong token" --> X["401"]
  G --> M["/mcp: tools/list, tools/call"]
  M --> E["SearchPostsEndpoint"]
```

{% hint style="warning" %}
It needs azu 1.25 or newer, which a new project requires. In an older project the command stops, says so and writes
nothing: set `version: ">= 1.25.0, < 2.0"` for azu in `shard.yml`, run `shards update azu` and run it again.
{% endhint %}

## Quickstart & command syntax

```bash
azu g mcp_tool SearchPosts query:string --read-only
```

| Argument or option | Meaning | Default |
|---|---|---|
| `name` | What the tool does: `SearchPosts` is offered as `search_posts` | required |
| `arguments` | What the agent sends, as `name:type` | none |
| `--read-only` | It changes nothing: served as a GET, and agents are told so | off |
| `--force` | Replace a tool that exists | off |

Connect an agent to `https://<your host>/mcp` with the header `Authorization: Bearer <AGENT_TOKEN>`. The command
writes a random token to the git-ignored `.env` and never prints it. In production set `AGENT_TOKEN` in the
environment: the app does not boot without it.

## Realistic output

```text
src/requests/agent_tools/search_posts_request.cr
src/responses/agent_tools/search_posts_response.cr
src/endpoints/agent_tools/search_posts_endpoint.cr
spec/agent_tools/search_posts_spec.cr
src/initializers/agents.cr    once
src/<project>.cr              the gate and the MCP server in `handlers`, once
.env                          AGENT_TOKEN, once
.env.example                  its name, without a value, once
```

{% code title="src/endpoints/agent_tools/search_posts_endpoint.cr" %}
```crystal
module Blog
  # A tool for AI agents: at /mcp by its name, and at /agent/search_posts. Both take the agent's token
  # (src/initializers/agents.cr).
  struct AgentTools::SearchPostsEndpoint
    include Azu::Endpoint(AgentTools::SearchPostsRequest, AgentTools::SearchPostsResponse)

    get "/agent/search_posts"
    # An agent decides by this text whether to call the tool: say what it does and what it gives back.
    description "Search posts."
    mcp_tool "search_posts", title: "Search posts"

    def call : AgentTools::SearchPostsResponse
      content_type "application/json"
      _agent = principal! # who calls: an Azu::Auth::Agent; 401 without one

      # Write the tool here, then answer AgentTools::SearchPostsResponse.new("...").
      raise Azu::Response::Error.new("search_posts is not written yet", HTTP::Status::NOT_IMPLEMENTED, [] of String)
    end
  end
end
```
{% endcode %}

{% code title="src/initializers/agents.cr" %}
```crystal
# AI agents: who gets in, and the MCP server that offers them the endpoints with `mcp_tool`. An agent connects to
# /mcp with the header `Authorization: Bearer <AGENT_TOKEN>`; without a known token nothing answers.
require "azu/mcp"

module AgentAccess
  # Every route of an agent's tool is below /agent/, so the gate covers it too.
  PATHS = ["/mcp", "/mcp/", "/agent/"]
  # AGENT_TOKEN comes from the environment or the git-ignored .env. Development falls back to a random one that
  # nobody knows; production refuses to boot without it.
  DIGEST = Azu::Auth::AgentToken.digest(Azu::Env.secret("AGENT_TOKEN"))

  # The agent a token belongs to, or nil. With several agents, keep a table of them with the digest of each
  # token (never the token) and look it up here.
  def self.find(token : String) : Azu::Auth::Agent?
    Azu::Auth::Agent.new("agent", "Agent") if Azu::Auth::AgentToken.digest(token) == DIGEST
  end

  def self.gate : Azu::Handler::AgentGate
    Azu::Handler::AgentGate.new(paths: PATHS) { |token, _context| find(token) }
  end

  def self.mcp : Azu::MCP::Handler
    Azu::MCP::Handler.new(Azu::App.default, info: Azu::MCP::Info.new("blog", "1.0.0"))
  end
end
```
{% endcode %}

The endpoint answers 501 until you write it. When the project's `handlers` is not the one `azu new` writes, it is left
alone and the command shows the lines to add.

### Offer an endpoint you already have

Add one line to it. An agent can then call it at `/mcp`, with the same checks as every other caller:

```crystal
mcp_tool "show_post", title: "Show a post"
```

### More than one agent

In a web project where people sign in, [`azu generate agents`](agents.md) gives every person agents of their own, with a page
to create and revoke them. The tools you generated keep working. After it, a new tool adds no `AGENT_TOKEN`, and
`AgentAccess.person(principal!)` is the person the calling agent works for.

Elsewhere, replace the body of `AgentAccess.find`: it gets a token and answers with the agent it belongs to.

## Do's and don'ts

{% hint style="success" %}
Do write the `description` and the `Azu::Doc` texts for the agent: it decides by them whether and how to call the tool.
{% endhint %}

{% hint style="danger" %}
Don't let a tool do what no agent should: ask a [policy](policy.md), or let a person decide in a [run](run.md).
{% endhint %}

## See also

- [Agents](agents.md)
- [Policy](policy.md)
- [MCP reference](https://github.com/azutoolkit/azu/blob/master/docs/reference/api/mcp.md)
