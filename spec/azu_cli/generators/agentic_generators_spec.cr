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

private MODEL = <<-CRYSTAL
  class Post
    include CQL::ActiveRecord::Model(Int64)
    db_context BlogDB, :posts

    property id : Int64?
    property title : String
    property user_id : Int64

    def initialize(@title : String, @user_id : Int64)
    end
  end

  CRYSTAL

# A project with the files `azu new` writes that the generators edit.
private def in_app(&)
  in_generated_project do |dir|
    Dir.mkdir_p("src/models")
    File.write("src/blog.cr", MAIN)
    File.write("src/worker.cr", WORKER)
    File.write("src/models/post.cr", MODEL)
    File.write(".env", "PORT=4000\n")
    File.write(".env.example", "PORT=4000\n")
    yield dir
  end
end

private def policy(questions = [] of String, owner : String? = nil, name = "Post")
  AzuCLI::Generate::Policy.new(name, questions, "Blog", owner: owner)
end

private def tool(name = "SearchPosts", attributes = {"query" => "string"}, read_only = false)
  AzuCLI::Generate::McpTool.new(name, attributes, "Blog", read_only: read_only)
end

describe AzuCLI::Generate::Policy do
  it "answers no to every question until a rule is written" do
    in_app do
      wiring = policy.render(".")
      source = File.read("src/policies/post_policy.cr")
      source.should contain "include Azu::Policy(::Post)"
      source.scan(/def (\w+)\? : Bool\n\s+false/).map(&.[1]).should eq %w(show update destroy)
      File.exists?("spec/policies/post_policy_spec.cr").should be_true
      wiring.advice.should be_empty
      main = File.read("src/blog.cr")
      main.index!(%(require "./policies/**")).should be > main.index!(%(require "./models/**"))
    end
  end

  it "answers yes to the owner, and never to an agent, with --owner" do
    in_app do
      policy(["update"], owner: "user_id").render(".")
      source = File.read("src/policies/post_policy.cr")
      source.should contain "human? && record.user_id.to_s == principal.id"
      source.should_not contain "def show?"
    end
  end

  it "refuses a model, a column or a question that cannot be" do
    in_app do
      expect_raises(ArgumentError, "no model Comment") { policy(name: "Comment").render(".") }
      expect_raises(ArgumentError, "Post has no `team_id`") { policy(owner: "team_id").render(".") }
      expect_raises(ArgumentError, "agent cannot be a question") { policy(["agent"]).render(".") }
      expect_raises(ArgumentError, "owner cannot be a question") { policy(["owner"], owner: "user_id").render(".") }
      Dir.exists?("src/policies").should be_false
    end
  end

  it "makes the signed-in user the principal where the app has generated authentication" do
    in_app do
      policy.render(".")
      File.exists?("src/middleware/session_principal.cr").should be_false
    end
  end
end

describe AzuCLI::Generate::AI do
  it "writes the answer with its rules, and names the environment without a value" do
    in_app do
      AzuCLI::Generate::AI.new("TicketTriage", {"severity" => "int32", "summary" => "string"}, "Blog").render(".")
      source = File.read("src/ai/ticket_triage.cr")
      source.should contain "getter severity : Int32"
      source.should contain "validate summary, presence: true"
      source.should contain "Azu::AI.ask(Answer, text, system: SYSTEM)"
      File.read("spec/ai/ticket_triage_spec.cr").should contain "Azu::AI.fake"
      File.read("src/initializers/ai.cr").should contain %(require "azu/ai")
      File.read(".env.example").should contain "AI_API_KEY=\n"
      File.read(".env").should_not contain "AI_API_KEY"
    end
  end

  it "answers text without fields, and writes the setup once" do
    in_app do
      AzuCLI::Generate::AI.new("TicketTriage", {"summary" => "string"}, "Blog").render(".")
      File.write("src/initializers/ai.cr", "# mine\n")
      AzuCLI::Generate::AI.new("ReleaseNotes", {} of String => String, "Blog").render(".")
      File.read("src/ai/release_notes.cr").should_not contain "struct Answer"
      File.read("src/initializers/ai.cr").should eq "# mine\n"
      File.read(".env.example").scan("AI_API_KEY").size.should eq 1
      File.read("src/blog.cr").scan(%(require "./ai/**")).size.should eq 1
    end
  end
end

describe AzuCLI::Generate::Run do
  it "defines the steps in the order given, and starts the runs worker before the queues block" do
    in_app do
      AzuCLI::Generate::Run.new("Refund", ["prepare", "confirm:approval", "issue"], "Blog").render(".")
      source = File.read("src/runs/refund_run.cr")
      definition = source[source.index!("Azu::Runs.define")..]
      positions = ["step :prepare", "approval :confirm", "step :issue"].map { |step| definition.index!(step) }
      positions.should eq positions.sort
      source.scan("NonRetryableError").size.should eq 2 # a step that is not written fails, it never looks done
      worker = File.read("src/worker.cr")
      worker.index!("runs_worker.start").should be < worker.index!("JoobQ.forge")
    end
  end

  it "edits the worker once" do
    in_app do
      %w(Refund Payout).each { |name| AzuCLI::Generate::Run.new(name, ["work"], "Blog").render(".") }
      File.read("src/worker.cr").scan("Azu::Runs.worker").size.should eq 1
    end
  end

  it "leaves a worker it does not know alone and says what to add" do
    in_app do
      File.write("src/worker.cr", "MyWorker.run\n")
      wiring = AzuCLI::Generate::Run.new("Refund", ["work"], "Blog").render(".")
      File.read("src/worker.cr").should eq "MyWorker.run\n"
      wiring.advice.join.should contain "Azu::Runs.worker"
    end
  end
end

describe AzuCLI::Generate::McpTool do
  it "puts the gate before CSRF and the MCP server last, once" do
    in_app do
      tool.render(".")
      tool("CreateNote", {"title" => "string"}).render(".")
      main = File.read("src/blog.cr")
      main.scan("AgentAccess.gate").size.should eq 1
      main.scan("AgentAccess.mcp").size.should eq 1
      main.index!("AgentAccess.gate").should be < main.index!("CSRF.default")
      main.index!("AgentAccess.mcp").should be > main.index!("Rescuer.new")
    end
  end

  it "keeps the agent's token in .env only, and the same one for the next tool" do
    in_app do
      tool.render(".")
      token = File.read(".env").match!(/^AGENT_TOKEN=([0-9a-f]{32,})$/m)[1]
      File.read(".env.example").should contain "AGENT_TOKEN=\n"
      tool("CreateNote", {"title" => "string"}).render(".")
      File.read(".env").scan(/^AGENT_TOKEN=[^\n]*$/m).map(&.[0]).should eq ["AGENT_TOKEN=#{token}"]
      Dir.glob("{src,spec}/**/*.cr").none? { |path| File.read(path).includes?(token) }.should be_true
    end
  end

  it "fills an empty AGENT_TOKEN, as in a copy of .env.example" do
    in_app do
      File.write(".env", "AGENT_TOKEN=\nPORT=4000\n")
      tool.render(".")
      File.read(".env").should match(/\AAGENT_TOKEN=[0-9a-f]{64}\nPORT=4000\n\z/)
    end
  end

  it "answers 501 until it is written, and is a GET only with --read-only" do
    in_app do
      tool(read_only: true).render(".")
      tool("CreateNote", {"title" => "string"}).render(".")
      search = File.read("src/endpoints/agent_tools/search_posts_endpoint.cr")
      search.should contain %(get "/agent/search_posts")
      search.should contain %(mcp_tool "search_posts")
      search.should contain "NOT_IMPLEMENTED"
      search.should contain "principal!"
      File.read("src/endpoints/agent_tools/create_note_endpoint.cr").should contain %(post "/agent/create_note")
    end
  end

  it "leaves a handler chain it does not know alone and says what to add" do
    in_app do
      File.write("src/blog.cr", own = MAIN.sub("] of HTTP::Handler", "].map(&.as(HTTP::Handler))"))
      wiring = tool.render(".")
      File.read("src/blog.cr").should eq own
      wiring.advice.join.should contain "AgentAccess.gate"
      wiring.advice.join.should contain "AgentAccess.mcp"
    end
  end

  it "does not replace a tool that exists without --force" do
    in_app do
      tool.render(".")
      expect_raises(ArgumentError, "already exist") { tool.render(".") }
    end
  end
end
