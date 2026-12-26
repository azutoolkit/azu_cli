require "ecr"
require "json"

module AzuCLI
  # The files that tell an AI coding agent (and a newcomer) how to work in a project: `AGENTS.md`, a
  # `CLAUDE.md` that imports it, and optionally `.mcp.json` for the Azu MCP server.
  class AgentFiles
    KINDS = %w[web api cli]
    # A project name becomes text in the files and a path: the same shape shard names have.
    NAME   = /\A[A-Za-z][A-Za-z0-9_-]*\z/
    MODULE = /\A[A-Z][A-Za-z0-9]*(::[A-Z][A-Za-z0-9]*)*\z/

    # *agents*: people have AI agents of their own in this app (`azu generate agents`). *native*: it has a desktop
    # window (`azu generate native`).
    def initialize(@name : String, @module_name : String, @kind : String = "web", @mcp_binary : String = "azu-mcp", @agents : Bool = false,
                   @native : Bool = false)
      raise ArgumentError.new("Invalid project name #{@name.inspect}") unless @name.matches?(NAME)
      raise ArgumentError.new("Invalid module name #{@module_name.inspect}") unless @module_name.matches?(MODULE)
      raise ArgumentError.new("Unknown project type #{@kind.inspect}: use #{KINDS.join(", ")}") unless KINDS.includes?(@kind)
    end

    def agents_md : String
      String.build { |io| ECR.embed("#{__DIR__}/templates/agents/AGENTS.md.ecr", io) }
    end

    # Claude Code reads CLAUDE.md; `@AGENTS.md` imports the one file every agent shares.
    def claude_md : String
      "@AGENTS.md\n"
    end

    def mcp_json : String
      {mcpServers: {azu: {command: @mcp_binary, args: ["serve"]}}}.to_pretty_json + "\n"
    end

    # name => content, in the order they are written.
    def files(mcp : Bool = false) : Hash(String, String)
      files = {"AGENTS.md" => agents_md, "CLAUDE.md" => claude_md}
      files[".mcp.json"] = mcp_json if mcp
      files
    end

    # The files that exist already (they are never replaced without `force`).
    def existing(root : String, mcp : Bool = false) : Array(String)
      files(mcp).keys.select { |name| File.exists?(File.join(root, name)) }
    end

    # Writes the files that are missing (all of them with `force`) and returns the names written.
    def write(root : String, mcp : Bool = false, force : Bool = false) : Array(String)
      files(mcp).compact_map do |name, content|
        path = File.join(root, name)
        next if File.exists?(path) && !force
        File.write(path, content)
        name
      end
    end
  end
end
