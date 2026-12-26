require "./base"
require "../agent_files"
require "../project_context"

module AzuCLI
  module Commands
    # `azu agents:init`: writes AGENTS.md and CLAUDE.md (and .mcp.json with --mcp) into the project.
    class AgentsInit < Base
      @mcp = false
      @force = false
      @dry_run = false

      def initialize
        super("agents:init", "Write AGENTS.md and CLAUDE.md so AI agents know how to work in this project")
      end

      protected def options(parser : OptionParser) : Nil
        parser.on("--mcp", "Also write .mcp.json, which registers the Azu MCP server (azu-mcp)") { @mcp = true }
        parser.on("--dry-run", "Show which files it would write; write nothing") { @dry_run = true }
        parser.on("-f", "--force", "Replace files that exist") { @force = true }
      end

      def execute : Result
        return usage_error("azu agents:init takes no arguments (got #{positional.join(" ")})") unless positional.empty?

        context = ProjectContext.new
        return Result.error("shard.yml not found: run 'azu agents:init' in the root of a project") unless context.project?

        files = AgentFiles.new(context.name, context.module_name, context.kind, ENV["AZU_MCP_BINARY"]? || "azu-mcp", agents: AzuCLI::Generate::Agents.installed?, native: AzuCLI::NativeApp.present?)
        kept = @force ? [] of String : files.existing(Dir.current, @mcp)
        written = @dry_run ? files.files(@mcp).keys - kept : files.write(Dir.current, @mcp, @force)

        written.each { |name| stdout.puts "#{@dry_run ? "would write" : "wrote"}  #{name}" }
        kept.each { |name| stdout.puts "kept  #{name} (it exists; --force replaces it)" }
        return Result.error("Nothing written: #{kept.join(", ")} exist. Pass --force to replace them.") if written.empty?
        success
      rescue ex : ArgumentError
        Result.error("#{ex.message} (from shard.yml and src/#{ProjectContext.new.name}.cr)")
      end

      protected def help_notes : String
        <<-HELP
          AGENTS.md says how to discover the project (azu context --json), how to run the CLI without a terminal,
          the everyday commands, where things are and the rules the generated code follows. CLAUDE.md imports it,
          so Claude Code and the tools that read AGENTS.md share one file. Edit AGENTS.md freely afterwards: it is
          yours. A file that exists is kept unless --force.

          Exit codes: 0 written, 1 not a project or nothing written, 2 invalid usage.
          HELP
      end

      def examples : Array(String)
        ["azu agents:init", "azu agents:init --mcp", "azu agents:init --dry-run"]
      end
    end
  end
end
