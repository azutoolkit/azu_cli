require "./agents"
require "./ai"
require "./auth"
require "./run"

module AzuCLI
  module Generate
    # What `azu new --type agentic` adds to a web project: sign-in, the agents page and the MCP server, durable runs,
    # and (unless --no-example) refunds: an agent asks, a model assesses, its person decides, a run issues.
    class Agentic
      def initialize(@app_module : String, @example : Bool = true)
      end

      # Writes into the project in the current directory, as `azu generate` does. Everything has to find its place: a
      # line to add by hand in a project made a moment ago is a mistake in the templates.
      def render : Nil
        Auth.new.render(Dir.current, interactive: false)
        wirings = [Agents.new(@app_module).render(".")]
        wiring = AppWiring.new(".")
        Run.install(wiring)
        wiring.file("src/runs/.gitkeep", "") unless @example # the app requires the directory
        wirings << wiring
        wirings << Refunds.new(@app_module).render(".") if @example
        advice = wirings.flat_map(&.advice)
        File.open("README.md", "a", &.puts(readme))
        raise "The new project could not be completed: #{advice.join("; ")}" unless advice.empty?
      end

      private def readme : String
        <<-MARKDOWN

          ## Agents

          People sign in and add their AI agents at `/account/agents`. An agent gets a token of its own, shown once, and
          connects to the MCP server at `/mcp` with `Authorization: Bearer <token>`. It works for the person who added it, and
          that person can revoke it at any time.

          The app needs Redis (`REDIS_URL`) and a second process that runs the steps of the durable runs:

          ```bash
          redis-server        # if none is running
          azu db:setup
          azu serve           # one terminal
          azu jobs:worker     # another one
          ```

          Add a tool with `azu generate mcp_tool`, a run with `azu generate run`. What a person must decide belongs in a run as
          an `approval` step, never in a tool.
          #{@example ? refunds : ""}
          MARKDOWN
      end

      private def refunds : String
        <<-MARKDOWN

          ### The example: refunds

          1. An agent calls the tool `request_refund`. That files the refund and starts the run in `src/runs/refund_run.cr`.
          2. The run asks a model what speaks for and against it (`src/ai/refund_assessment.cr`). The order number, the amount and
             the reason go to the provider in `src/initializers/ai.cr`. The model only advises.
          3. The agent's person approves or declines at `/refunds`. No agent can.
          4. The run marks the refund as issued. **No money moves**: a comment in the run shows where your payment call goes.

          In development it works without a model: set `AI_API_KEY` in `.env` to get assessments. **In production the app does not
          boot without `AI_API_KEY`.** To do without a model, remove `AssessStep`'s question to it (let the step call
          `::Refund.assess(input.id, "", nil)`), `src/ai`, `spec/ai`, `src/initializers/ai.cr` and the line that requires `./ai/**`.
          MARKDOWN
      end

      # The example. Its columns are its model's: src/azu_cli/templates/agentic/src/models/refund.cr.ecr.
      class Refunds < TemplateFiles
        COLUMNS = {
          "user_id" => "references", "agent" => "string", "order_number" => "string", "amount_cents" => "int64",
          "reason" => "text", "status" => "string", "run_id" => "string", "assessment" => "text?", "concern" => "string?",
        }
        ONE_PER_ORDER = "index [:user_id, :order_number], unique: true"

        class Tree < Teeplate::FileTree
          directory "#{__DIR__}/../templates/agentic"

          getter app_module : String
          getter app_dir : String
          getter database : String

          def initialize(@app_module : String, @app_dir : String, @database : String)
          end
        end

        def tree : Teeplate::FileTree
          Tree.new(app_module, app_dir, database)
        end

        protected def wire(wiring : AppWiring) : Nil
          wiring.require_directory("policies", before: %w[requests validators services endpoints])
          wiring.file(Policy::SESSION_PRINCIPAL, Policy.session_principal_source(app_module))
          AI.install(wiring)
          migrate(wiring, "create_refunds", COLUMNS, [ONE_PER_ORDER])
          Navigation.register(wiring.root, "Refunds", "/refunds")
        end
      end
    end
  end
end
