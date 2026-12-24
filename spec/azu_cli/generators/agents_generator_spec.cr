require "../../spec_helper"
require "../../support/generator_helpers"

include GeneratorHelpers

private MAIN = <<-CRYSTAL
  module Blog
    def self.handlers : Array(HTTP::Handler)
      [
        Azu::Handler::CSRF.default,
        Azu::Handler::Rescuer.new,
      ] of HTTP::Handler
    end
  end

  require "./initializers/**"

  require "./models/**"
  require "./requests/**"
  require "./services/**"
  require "./middleware/**"
  require "./responses/**"
  require "./pages/**"
  require "./endpoints/**"

  CRYSTAL

private WORKER = "require \"./blog\"\n\n# Starts the queues and blocks\nJoobQ.forge\n"

private AUTHENTICATION = "module Authentication\n  def current_user : User?\n  end\nend\n"

# A web project where people sign in, as far as the generator looks.
private def in_app(&)
  in_generated_project do |dir|
    %w[src/models src/middleware public/templates/helpers].each { |path| Dir.mkdir_p(path) }
    File.write("src/blog.cr", MAIN)
    File.write("src/worker.cr", WORKER)
    File.write("src/models/user.cr", "class User\nend\n")
    File.write("src/middleware/authentication.cr", AUTHENTICATION)
    File.write("public/templates/helpers/_sections.jinja", "{# azu:sections:end #}\n")
    File.write(".env", "PORT=4000\n")
    File.write(".env.example", "PORT=4000\n")
    yield dir
  end
end

private def agents
  AzuCLI::Generate::Agents.new("Blog")
end

private def tool(name = "SearchPosts")
  AzuCLI::Generate::McpTool.new(name, {"query" => "string"}, "Blog", read_only: true)
end

private INITIALIZER = AzuCLI::Generate::McpTool::INITIALIZER
private TOOL_SPEC   = "spec/agent_tools/search_posts_spec.cr"

describe AzuCLI::Generate::Agents do
  it "writes the model, its table, the page, the gate and the link" do
    in_app do
      agents.render(".").advice.should be_empty
      File.read("src/models/agent.cr").should contain "db_context BlogDB, :agents"
      migration = File.read(Dir.glob("src/db/migrations/*_create_agents.cr").first)
      migration.should contain "text :token_digest, unique: true"
      migration.should contain "foreign_key [:user_id], references: :users"
      File.read("src/db/schema.cr").should contain "table :agents do"
      File.exists?("public/templates/blog/agents/index_page.jinja").should be_true
      File.read("public/templates/helpers/_sections.jinja").should contain %(href="/account/agents")
      main = File.read("src/blog.cr")
      main.index!("AgentAccess.gate").should be < main.index!("CSRF.default")
      File.read(".env").should_not contain "AGENT_TOKEN"
    end
  end

  it "refuses a project where nobody signs in, one that has it, and one with an agents table of its own" do
    in_app do
      AzuCLI::Generate::Agents.problem.should be_nil
      File.delete("src/middleware/authentication.cr")
      AzuCLI::Generate::Agents.problem.to_s.should contain "azu generate auth"
      File.write("src/middleware/authentication.cr", AUTHENTICATION)
      agents.render(".")
      AzuCLI::Generate::Agents.problem.to_s.should contain "already"
    end
    in_app do
      Dir.mkdir_p("src/db/migrations")
      File.write("src/db/migrations/20200101000000_create_agents.cr", "")
      AzuCLI::Generate::Agents.problem.to_s.should contain "20200101000000_create_agents.cr"
    end
  end

  it "replaces the initializer of AGENT_TOKEN, moves the tools' specs and says the token is out of use" do
    in_app do
      tool.render(".")
      File.read(TOOL_SPEC).should contain %(Azu::Env.secret("AGENT_TOKEN"))
      wiring = agents.render(".")
      File.read(INITIALIZER).should contain "class_property lookup :"
      spec = File.read(TOOL_SPEC)
      spec.should_not contain "AGENT_TOKEN"
      spec.should contain "SpecAgent::TOKEN"
      spec.scan(%(require "../support/spec_agent")).size.should eq 1
      wiring.advice.join.should contain "AGENT_TOKEN opens nothing any more"
      File.read("src/blog.cr").scan("AgentAccess.gate").size.should eq 1
    end
  end

  it "replaces the initializer azu_cli 0.3.0 wrote, which left /mcp/ out of the gate" do
    in_app do
      tool.render(".")
      File.write(INITIALIZER, old = File.read(INITIALIZER).sub(%("/mcp/", ), ""))
      Digest::SHA256.hexdigest(old).should eq "1bc85f4826cc5f70ff2bfc471ff08fc67fc6ad5d74233965c6b430271ac7707e" # as published with 0.3.0
      agents.render(".")
      File.read(INITIALIZER).should contain "class_property lookup :"
      File.read(INITIALIZER).should contain %(PATHS = ["/mcp", "/mcp/", "/agent/"])
    end
  end

  it "leaves an edited initializer alone, writes the lookup beside it and says what to change" do
    in_app do
      tool.render(".")
      File.write(INITIALIZER, own = File.read(INITIALIZER).sub(%("Agent"), %("Mine")))
      wiring = agents.render(".")
      File.read(INITIALIZER).should eq own
      beside = File.read("src/initializers/agents_table.cr")
      beside.should contain "class_property lookup :"
      beside.should contain "def self.person("
      beside.should_not contain "def self.find("
      File.read(TOOL_SPEC).should contain "AGENT_TOKEN"
      wiring.advice.join.should contain "lookup.call(Azu::Auth::AgentToken.digest(token))"
    end
  end

  it "makes the next tool use the table" do
    in_app do
      agents.render(".")
      tool.render(".")
      File.read(TOOL_SPEC).should contain %(require "azu/testing"\nrequire "../support/spec_agent"\n)
      File.read(TOOL_SPEC).should_not contain "AGENT_TOKEN"
      File.read(".env").should_not contain "AGENT_TOKEN"
      File.read(".env.example").should_not contain "AGENT_TOKEN"
      File.read(INITIALIZER).should contain "class_property lookup :"
    end
  end
end

describe AzuCLI::Generate::Agentic do
  # The files `azu new --type agentic` writes, without installing shards.
  project = ->(example : Bool, check : Proc(Nil)) do
    in_generated_project do
      AzuCLI::Generate::Project.new(project: "desk", module_name: "Desk", author: "A", email: "a@example.com", license: "MIT",
        project_type: "web", database: "sqlite", test_framework: "spec", ci_setup: "None", docker_support: false,
        git_init: false, include_example: example, include_joobq: true, env: "development", frontend: "tailwind")
        .render("desk", force: false, interactive: false, list: false, color: false)
      Dir.cd("desk") do
        AzuCLI::Generate::Agentic.new("Desk", example: example).render
        check.call
      end
    end
  end

  it "adds sign-in, agents, runs and the refunds example to a web project" do
    project.call(true, -> do
      %w[src/middleware/authentication.cr src/models/agent.cr src/models/refund.cr src/runs/refund_run.cr src/initializers/runs.cr
        src/initializers/ai.cr src/middleware/session_principal.cr public/templates/desk/refunds/index_page.jinja
        spec/support/spec_agent.cr].reject { |path| File.exists?(path) }.should be_empty
      tables = Dir.glob("src/db/migrations/*.cr").sort.map { |path| File.basename(path, ".cr").sub(/\A\d+_/, "") }
      tables.should eq %w[create_users create_agents create_refunds]
      File.read("src/db/schema.cr").should contain "index [:user_id, :order_number], unique: true"
      File.read("src/worker.cr").scan("Azu::Runs.worker").size.should eq 1
      File.read("src/desk.cr").scan("AgentAccess.").size.should eq 2
      File.read("README.md").should contain "`AI_API_KEY`"
      File.read(".env").should_not contain "AGENT_TOKEN"
      nil
    end)
  end

  it "has no refunds and needs no model without the example" do
    project.call(false, -> do
      Dir.glob("**/*refund*").should be_empty
      Dir.exists?("src/runs").should be_true # src/desk.cr requires it
      File.exists?("src/initializers/ai.cr").should be_false
      File.exists?("src/models/agent.cr").should be_true
      File.read("README.md").should_not contain "AI_API_KEY"
      nil
    end)
  end
end
