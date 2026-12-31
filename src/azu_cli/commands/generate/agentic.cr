require "../generate"

module AzuCLI
  module Commands
    # The generators for an app that works with AI agents and models: `policy`, `ai`, `run`, `mcp_tool` and
    # `agents`.
    class Generate < Base
      private def generate_policy : Result
        if message = azu_lacks("policy.cr", "Azu::Policy")
          return error(message)
        end
        generator = Generators::Policy.new(@generator_name, @actions, Utils.project_module_name, owner: @options["owner"]?)
        write_app_files(generator)
        if Generators::Policy.session_users?
          note("In the endpoint: `include SessionPrincipal`, then `authorize record, #{generator.class_name}, :#{generator.questions.first}?`")
        else
          note("A policy asks about the request's principal, and this app signs nobody in yet: `azu generate auth`, or set `c.auth.authenticate`")
        end
        success("Generated policy #{generator.class_name} successfully")
      rescue ex : ArgumentError
        usage_error(ex.message.to_s)
      end

      private def generate_ai : Result
        if message = azu_lacks("ai/ai.cr", "azu/ai")
          return error(message)
        end
        generator = Generators::AI.new(@generator_name, @attributes, Utils.project_module_name)
        write_app_files(generator)
        note("Set AI_API_KEY in the git-ignored .env to ask a real model. In production the app does not boot without it")
        success("Generated model question #{generator.class_name} successfully")
      rescue ex : ArgumentError
        usage_error(ex.message.to_s)
      end

      private def generate_run : Result
        if message = azu_lacks("runs/runs.cr", "azu/runs")
          return error(message)
        end
        unless File.exists?("src/initializers/joobq.cr") && ShardFile.dependency?("joobq")
          return error("Durable runs are kept by JoobQ, which this project does not have: azu generate joobq, then shards install")
        end
        if Dir.exists?("lib/joobq") && !Dir.exists?("lib/joobq/src/pro/workflows")
          return error("This project's joobq has no workflows: require joobq `#{Generators::JoobQ::VERSION}` in shard.yml, then update it (`shards update joobq`) and generate the run again")
        end
        generator = Generators::Run.new(@generator_name, positional[2..]? || [] of String, Utils.project_module_name)
        write_app_files(generator)
        note("Start it with #{generator.class_name}.start(id, principal: principal!); the worker (azu jobs:worker) runs its steps")
        unless generator.approvals.empty?
          note("A person decides with Azu::Runs.approve in an endpoint, or azu runs:approve in a terminal")
        end
        success("Generated run #{generator.class_name} successfully")
      rescue ex : ArgumentError
        usage_error(ex.message.to_s)
      end

      private def generate_task : Result
        if message = azu_lacks(Generators::Task::MODULE, "app_tasks")
          return error(message)
        end
        generator = Generators::Task.new(@generator_name, positional[2..]? || [] of String, Utils.project_module_name)
        write_app_files(generator)
        note("Run it with #{generator.call}, or from the Task Runner in /dev-dashboard")
        success("Generated task #{generator.name} successfully")
      rescue ex : ArgumentError
        usage_error(ex.message.to_s)
      end

      private def generate_mcp_tool : Result
        if message = azu_lacks("mcp/mcp.cr", "azu/mcp") || azu_lacks("handler/agent_gate.cr", "Azu::Handler::AgentGate")
          return error(message)
        end
        unless @actions.empty?
          return usage_error("A tool takes arguments as name:type, not #{@actions.join(", ")}")
        end
        generator = Generators::McpTool.new(@generator_name, @attributes, Utils.project_module_name, read_only: @options.has_key?("read-only"))
        write_app_files(generator)
        if generator.agents_table?
          note("Your agents have the tool as soon as the app runs with it. In it, AgentAccess.person(principal!) is the person the agent works for")
        else
          note("An agent connects to /mcp with `Authorization: Bearer <#{Generators::McpTool::TOKEN}>`; the token is in the git-ignored .env")
        end
        success("Generated MCP tool #{generator.snake_case_name} successfully")
      rescue ex : ArgumentError
        usage_error(ex.message.to_s)
      end

      private def generate_agents : Result
        if message = azu_lacks("mcp/mcp.cr", "azu/mcp") || azu_lacks("handler/agent_gate.cr", "Azu::Handler::AgentGate")
          return error(message)
        end
        if ProjectDetector.new.api_project?
          return error("People create their agents on a page of the app, after signing in: that is for web projects. In an API project, azu generate mcp_tool takes one agent, by AGENT_TOKEN")
        end
        if problem = Generators::Agents.problem
          return error(problem)
        end
        write_app_files(Generators::Agents.new(Utils.project_module_name))
        note("Run azu db:migrate, sign in and create an agent at #{Generators::Agents::ROUTE}: its token is shown once")
        success("Generated the agents page successfully")
      rescue ex : ArgumentError
        usage_error(ex.message.to_s)
      end

      # Why the installed azu cannot carry the generated code, if it cannot (*source* is below its `src/azu`).
      private def azu_lacks(source : String, feature : String) : String?
        return if !Dir.exists?("lib/azu") || File.exists?(File.join("lib/azu/src/azu", source))
        "This project's azu has no `#{feature}`: #{AZU_UPDATE_HINT} and generate it again"
      end

      private def write_app_files(generator : Generators::AppFiles) : Nil
        wiring = generator.render(".", force: @force)
        (generator.files.keys + wiring.changed).each { |path| Logger.info("  #{path}") }
        wiring.advice.each { |text| note(text, warning: true) }
      end

      # Says what to know or do next, here and in the preview (`azu generate` on a terminal, --yes, --json).
      private def note(text : String, warning : Bool = false) : Nil
        warning ? Logger.warn(text) : Logger.info(text)
        GeneratePlan.note(text)
      end
    end
  end
end
