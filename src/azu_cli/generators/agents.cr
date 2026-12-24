require "teeplate"
require "./app_wiring"
require "./mcp_tool"
require "./migration"
require "./navigation"
require "./policy"

module AzuCLI
  module Generate
    # Files kept as templates below `src/azu_cli/templates`, for a generator that writes many: `files` gives them rendered,
    # by their path in the project.
    abstract class TemplateFiles < AppFiles
      getter app_dir : String
      getter database : String

      def initialize(app_module : String)
        super(app_module)
        @app_dir = app_module.underscore
        @database = Utils.detect_schema_info[0]
      end

      abstract def tree : Teeplate::FileTree

      getter files : Hash(String, String) do
        tree.file_entries.to_h { |entry| {entry.path, String.build { |io| entry.write_to(io) }} }
      end

      protected def migrate(wiring : AppWiring, name : String, columns : Hash(String, String), options = [] of String) : Nil
        directory = File.join(wiring.root, AzuCLI::Config::Paths::MIGRATIONS)
        return unless Dir.glob(File.join(directory, "*_#{name}.cr")).empty? # with --force: the table is there
        Dir.mkdir_p(directory)
        migration = Migration.new(name, columns)
        migration.table_options = options
        migration.render(directory, interactive: false)
        wiring.changed.concat(Dir.glob(File.join(directory, "*_#{name}.cr")).map { |path| Path[path].relative_to(wiring.root).to_s })
      end
    end

    # `azu generate agents`: a person's own AI agents. A table with the digest of each token, a page where the signed-in
    # person creates and revokes them, and the gate that looks them up there.
    #
    #   src/models/agent.cr and its migration, src/{endpoints,pages,requests}/agents/, the page's template
    #   src/initializers/agents.cr, the gate and the MCP server in the app's handlers
    #   spec/agents/agent_access_spec.cr, spec/support/spec_agent.cr
    class Agents < TemplateFiles
      COLUMNS = {
        "user_id" => "references", "name" => "string", "token_digest" => "string:unique", "token_hint" => "string",
        "last_used_at" => "time?", "revoked_at" => "time?",
      }
      ROUTE        = "/account/agents"
      SPEC_TOKEN   = "SpecAgent::TOKEN"
      SPEC_REQUIRE = %(require "../support/spec_agent")

      class Tree < Teeplate::FileTree
        directory "#{__DIR__}/../templates/agents_page"

        getter app_module : String
        getter app_dir : String
        getter database : String

        def initialize(@app_module : String, @app_dir : String, @database : String)
        end

        def server_name : String
          McpTool.server_name(app_module)
        end
      end

      # Beside an initializer the person edited, what the table needs goes here.
      BESIDE = "src/initializers/agents_table.cr"

      # Whether *root* looks its agents up in the table.
      def self.installed?(root : String = ".") : Bool
        [McpTool::INITIALIZER, BESIDE].any? do |name|
          path = File.join(root, name)
          File.exists?(path) && File.read(path).includes?("class_property lookup :")
        end
      end

      # Why it cannot be generated into *root*, if it cannot.
      def self.problem(root : String = ".") : String?
        return "A person needs to sign in to have agents: azu generate auth first, then generate agents again" unless Policy.session_users?(root)
        if (name = Utils.project_module_name) == "Agent"
          return "The model is the class Agent, which is this project's own module (#{name}): it cannot have both"
        end
        return "This project's agents are in a table already (#{McpTool::INITIALIZER})" if installed?(root)
        taken = Dir.glob(File.join(root, AzuCLI::Config::Paths::MIGRATIONS, "*_create_agents.cr")).map { |path| Path[path].relative_to(root).to_s }
        "The project has an agents table of its own (#{taken.join(", ")}): it would be replaced" unless taken.empty?
      end

      def tree : Teeplate::FileTree
        Tree.new(app_module, app_dir, database)
      end

      getter files : Hash(String, String) do
        super.reject(McpTool::INITIALIZER) # `wire` decides about the one that is there
      end

      protected def wire(wiring : AppWiring) : Nil
        look_up_in_table(wiring)
        McpTool.install_handlers(wiring)
        migrate(wiring, "create_agents", COLUMNS)
        Navigation.register(wiring.root, "Agents", ROUTE)
      end

      # Replaces the initializer of the one AGENT_TOKEN, but only as `generate mcp_tool` wrote it: an edited one is the
      # person's, and goes on deciding who gets in until they change it.
      private def look_up_in_table(wiring : AppWiring) : Nil
        text = initializer
        path = File.join(wiring.root, McpTool::INITIALIZER)
        return wiring.file(McpTool::INITIALIZER, text) unless File.exists?(path)

        unless McpTool.generated_initializer?(File.read(path), app_module)
          wiring.file(BESIDE, beside(text))
          wiring.advice << "#{McpTool::INITIALIZER} was edited, so it stays as it is, and the agents table is not asked yet. " \
                           "Let `find` answer `lookup.call(Azu::Auth::AgentToken.digest(token))`; the new specs fail until then"
          return
        end

        wiring.replace(McpTool::INITIALIZER, text)
        move_specs(wiring)
        wiring.advice << "The token in AGENT_TOKEN opens nothing any more: create an agent at #{ROUTE} and give its token to the client. " \
                         "Remove AGENT_TOKEN from .env, .env.example and your deployment"
      end

      private def initializer : String
        entry = tree.file_entries.find!(&.path.==(McpTool::INITIALIZER))
        String.build { |io| entry.write_to(io) }
      end

      # What the initializer adds to the one `generate mcp_tool` wrote: the prefix, the lookup and `person`.
      private def beside(text : String) : String
        table = text[text.index!("  # What every token starts with")...text.index!("  # The agent a token belongs to")]
        person = text[text.index!("  # The person the calling agent works for")...text.index!("  def self.gate")]
        "# The agents table (azu generate agents), for `AgentAccess.find` in agents.cr to ask.\nrequire \"./agents\"\n\nmodule AgentAccess\n#{table}#{person.rstrip}\nend\n"
      end

      # The specs `generate mcp_tool` wrote used AGENT_TOKEN.
      private def move_specs(wiring : AppWiring) : Nil
        Dir.glob(File.join(wiring.root, "spec/agent_tools/*_spec.cr")).sort.each do |path|
          source = File.read(path)
          next unless source.includes?(McpTool::SPEC_TOKEN)
          moved = source.gsub(McpTool::SPEC_TOKEN, SPEC_TOKEN)
          moved = moved.sub(%(require "azu/testing"\n), %(require "azu/testing"\n#{SPEC_REQUIRE}\n)) unless moved.includes?(SPEC_REQUIRE)
          wiring.replace(Path[path].relative_to(wiring.root).to_s, moved)
        end
      end
    end
  end
end
