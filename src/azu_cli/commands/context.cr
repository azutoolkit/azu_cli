require "./base"
require "../project_context"

module AzuCLI
  module Commands
    # A snapshot of the project in the current directory, read from its files (nothing is compiled or run).
    class Context < Base
      def initialize
        super("context", "Describe the project: versions, database, models, routes, jobs, environment names")
      end

      def declares_options? : Bool
        true
      end

      def native_json? : Bool
        true
      end

      def machine_output? : Bool
        true
      end

      def execute : Result
        return usage_error("azu context takes no arguments (got #{positional.join(" ")})") unless positional.empty?

        context = ProjectContext.new
        return Result.error("shard.yml not found: run 'azu context' in the root of a project") unless context.project?

        stdout.puts json? ? context.to_json : context.to_text.chomp
        success
      end

      protected def help_notes : String
        <<-HELP
        Reads shard.yml, shard.lock, src/ and .env.example; it compiles nothing, runs nothing and connects to
        nothing, so it is instant and safe anywhere. Routes are the ones written in src/endpoints (`azu routes`
        compiles the application and is exact). Environment variables are listed by name with "set" or
        "not set": never a value.

        --json is the first thing to give an AI agent working in the project.

        Exit codes: 0 success, 1 not a project, 2 invalid usage.
        HELP
      end

      def examples : Array(String)
        ["azu context", "azu context --json"]
      end
    end
  end
end
