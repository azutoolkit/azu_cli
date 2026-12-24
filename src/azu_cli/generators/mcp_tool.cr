require "./app_wiring"
require "./resource"

module AzuCLI
  module Generate
    # `azu generate mcp_tool SearchPosts query:string [--read-only]`: an endpoint AI agents call as an MCP tool (azu's
    # `require "azu/mcp"`), behind a token.
    #
    #   src/{requests,responses,endpoints}/agent_tools/search_posts_*.cr
    #   spec/agent_tools/search_posts_spec.cr
    #   src/initializers/agents.cr, the gate and the MCP server in the app's handlers, AGENT_TOKEN in .env (once)
    class McpTool < AppFiles
      INITIALIZER = "src/initializers/agents.cr"
      TOKEN       = "AGENT_TOKEN"
      GATE        = "# AI agents, by their token. First, so that CSRF knows them: they have no cookie and no form token.\nAgentAccess.gate,"
      SERVER      = "AgentAccess.mcp,"
      SETTINGS    = <<-ENV
        # The token an AI agent sends to /mcp and /agent/ (src/initializers/agents.cr). Required in production.
        # Generate with: openssl rand -hex 32
        AGENT_TOKEN=

        ENV

      getter snake_case_name : String
      getter base_name : String
      getter fields : Array(Field)
      getter? read_only : Bool
      # Whether the project keeps its agents in a table (`azu generate agents`) instead of the one AGENT_TOKEN.
      getter? agents_table : Bool

      def initialize(name : String, attributes : Hash(String, String), app_module : String, @read_only : Bool = false, root : String = ".")
        super(app_module)
        @agents_table = Agents.installed?(root)
        @snake_case_name = name.underscore.chomp("_tool").presence || raise ArgumentError.new("Name the tool after what it does, for example `SearchPosts`")
        @base_name = @snake_case_name.camelcase
        if message = AppFiles.fields_error(attributes)
          raise ArgumentError.new(message)
        end
        @fields = attributes.map { |field, type| Field.new(field, type) }
      end

      def route : String
        "/agent/#{snake_case_name}"
      end

      def files : Hash(String, String)
        {
          "src/requests/agent_tools/#{snake_case_name}_request.cr"   => request_source,
          "src/responses/agent_tools/#{snake_case_name}_response.cr" => response_source,
          "src/endpoints/agent_tools/#{snake_case_name}_endpoint.cr" => endpoint_source,
          "spec/agent_tools/#{snake_case_name}_spec.cr"              => spec_source,
        }
      end

      protected def wire(wiring : AppWiring) : Nil
        wiring.file(INITIALIZER, McpTool.initializer_source(app_module)) unless agents_table?
        McpTool.install_handlers(wiring)
        return if agents_table?
        wiring.document_setting(TOKEN, SETTINGS)
        wiring.secret(TOKEN)
      end

      # The gate before every other handler and the MCP server after them.
      def self.install_handlers(wiring : AppWiring) : Nil
        wiring.handlers(GATE, SERVER, marker: "AgentAccess.gate")
      end

      def request_source : String
        String.build do |io|
          io << "module " << app_module << "\n  # The tool's arguments. An agent reads each `Azu::Doc`, so say there what belongs in the field.\n"
          io << "  struct AgentTools::" << base_name << "Request\n    include Azu::Request\n"
          fields.each do |field|
            io << "\n    @[Azu::Doc(" << title(field.name).inspect << ")]\n    getter " << field.name << " : " << field.crystal_type << '\n'
          end
          rules = fields.select { |field| field.string? && !field.nilable? }
          io << '\n' unless rules.empty?
          rules.each { |field| io << "    validate " << field.name << ", presence: true, size: 1..500\n" }
          io << "  end\nend\n"
        end
      end

      def response_source : String
        <<-CRYSTAL
          module #{app_module}
            # What the tool answers. Its fields are the tool's output schema.
            struct AgentTools::#{base_name}Response
              include Azu::Response
              include JSON::Serializable

              getter result : String

              def initialize(@result : String)
              end

              def render
                to_json
              end
            end
          end

          CRYSTAL
      end

      def endpoint_source : String
        <<-CRYSTAL
          module #{app_module}
            # A tool for AI agents: at /mcp by its name, and at #{route}. Both take the agent's token
            # (src/initializers/agents.cr).
            struct AgentTools::#{base_name}Endpoint
              include Azu::Endpoint(AgentTools::#{base_name}Request, AgentTools::#{base_name}Response)

              #{read_only? ? "get" : "post"} "#{route}"
              # An agent decides by this text whether to call the tool: say what it does and what it gives back.
              description "#{title(snake_case_name)}."
              mcp_tool "#{snake_case_name}", title: "#{title(snake_case_name)}"

              def call : AgentTools::#{base_name}Response
                content_type "application/json"
                _agent = principal! # who calls: an Azu::Auth::Agent; 401 without one

                # Write the tool here, then answer AgentTools::#{base_name}Response.new("...").
                raise Azu::Response::Error.new("#{snake_case_name} is not written yet", HTTP::Status::NOT_IMPLEMENTED, [] of String)
              end
            end
          end

          CRYSTAL
      end

      # How a spec comes by a token: the one in the environment, or the agent of spec/support/spec_agent.cr.
      SPEC_TOKEN = %(Azu::Env.secret("#{TOKEN}"))

      private def spec_token : String
        agents_table? ? Agents::SPEC_TOKEN : SPEC_TOKEN
      end

      private def spec_support : String
        agents_table? ? "\n#{Agents::SPEC_REQUIRE}" : ""
      end

      def spec_source : String
        arguments = fields.empty? ? "{} of String => String" : "{#{fields.map { |field| "#{field.name}: #{sample(field)}" }.join(", ")}}"
        call = read_only? ? %(client.get("#{route}", params: #{arguments})) : %(client.post("#{route}", json: #{arguments}))
        <<-CRYSTAL
          require "../spec_helper"
          require "azu/testing"#{spec_support}

          describe #{app_module}::AgentTools::#{base_name}Endpoint do
            # The app's own agent handlers. A chain of its own, because a handler belongs to one chain only.
            chain = -> { [Azu::Handler::Rescuer.new, AgentAccess.gate, AgentAccess.mcp] of HTTP::Handler }

            it "takes nobody without the agent's token" do
              client = Azu::Testing::Client.new(handlers: chain.call)

              #{call}.status_code.should eq 401
              client.post("/mcp", json: {jsonrpc: "2.0", id: 1, method: "tools/list"}).status_code.should eq 401
              #{app_module}.handlers.map(&.class).should contain Azu::Handler::AgentGate
            end

            it "is offered to the agent" do
              client = Azu::Testing::Client.new(handlers: chain.call).as_agent(#{spec_token})

              answer = client.post("/mcp", json: {jsonrpc: "2.0", id: 1, method: "tools/list"})
              answer.status_code.should eq 200
              answer.json["result"]["tools"].as_a.map(&.["name"].as_s).should contain "#{snake_case_name}"
            end

            # Replace this with what the tool does, once it is written.
            it "says that it is not written yet" do
              client = Azu::Testing::Client.new(handlers: chain.call).as_agent(#{spec_token})

              #{call}.status_code.should eq 501
            end
          end

          CRYSTAL
      end

      # The name the MCP server gives itself.
      def self.server_name(app_module : String) : String
        app_module.underscore.gsub("::", "-").tr("_/", "--")
      end

      # Whether *text* is the initializer as this or an earlier azu_cli wrote it: 0.3.0 left /mcp/ out of `PATHS`. `Agents`
      # replaces only such a file, so after a change below the text before it has to be recognised here too.
      def self.generated_initializer?(text : String, app_module : String) : Bool
        source = initializer_source(app_module)
        text.in?(source, source.sub(%("/mcp/", ), ""))
      end

      def self.initializer_source(app_module : String) : String
        <<-CRYSTAL
          # AI agents: who gets in, and the MCP server that offers them the endpoints with `mcp_tool`. An agent connects to
          # /mcp with the header `Authorization: Bearer <AGENT_TOKEN>`; without a known token nothing answers.
          require "azu/mcp"

          module AgentAccess
            # Every route of an agent's tool is below /agent/, so the gate covers it too.
            PATHS = ["/mcp", "/mcp/", "/agent/"]
            # AGENT_TOKEN comes from the environment or the git-ignored .env. Development falls back to a random one that
            # nobody knows; production refuses to boot without it.
            DIGEST = Azu::Auth::AgentToken.digest(Azu::Env.secret("#{TOKEN}"))

            # The agent a token belongs to, or nil. With several agents, keep a table of them with the digest of each
            # token (never the token) and look it up here.
            def self.find(token : String) : Azu::Auth::Agent?
              Azu::Auth::Agent.new("agent", "Agent") if Azu::Auth::AgentToken.digest(token) == DIGEST
            end

            def self.gate : Azu::Handler::AgentGate
              Azu::Handler::AgentGate.new(paths: PATHS) { |token, _context| find(token) }
            end

            def self.mcp : Azu::MCP::Handler
              Azu::MCP::Handler.new(Azu::App.default, info: Azu::MCP::Info.new("#{server_name(app_module)}", "1.0.0"))
            end
          end

          CRYSTAL
      end
    end
  end
end
